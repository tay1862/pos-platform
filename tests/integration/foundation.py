"""Validate FND-01 contracts and smoke-test the API with an isolated PostgreSQL."""

import argparse
import json
import os
from pathlib import Path
import select
import socket
import subprocess
from urllib.error import HTTPError
from urllib.request import urlopen
from uuid import uuid4

import yaml
from jsonschema import Draft202012Validator, FormatChecker
from openapi_spec_validator import validate

ROOT = Path(__file__).resolve().parents[2]
COMPOSE_FILE = ROOT / "deploy/compose/development.yaml"
OPENAPI_FILE = ROOT / "contracts/openapi.yaml"
EVENT_FILE = ROOT / "contracts/events/envelope.v1.schema.json"
HEALTH_CASES = (
    ("/v1/health/live", 200, "live"),
    ("/v1/health/ready", 200, "ready"),
    ("/v1/health/ready", 503, "TEMPORARY_UNAVAILABLE"),
)


def validate_response(openapi, path, status, payload, expected):
    response = openapi["paths"][path]["get"]["responses"][str(status)]
    content = response["content"]["application/json"]
    component = content["schema"]["$ref"].removeprefix("#/components/schemas/")
    schema = openapi["components"]["schemas"][component]
    Draft202012Validator(schema, format_checker=FormatChecker()).validate(payload)
    actual = payload["data"]["status"] if status == 200 else payload["error"]["code"]
    if actual != expected:
        raise AssertionError(f"{path}: expected {expected}, got {actual}")


def check_contracts(openapi):
    validate(openapi)
    for path, status, expected in HEALTH_CASES:
        response = openapi["paths"][path]["get"]["responses"][str(status)]
        example = response["content"]["application/json"]["example"]
        validate_response(openapi, path, status, example, expected)
    print("PASS OpenAPI 3.1 and 3 response examples", flush=True)
    checkout = Draft202012Validator({
        "$ref": "#/components/schemas/CheckoutCommit",
        "components": openapi["components"],
    }, format_checker=FormatChecker())
    transfer = {"method": "TRANSFER", "tender_id": "a72e4985-b34c-4a94-932d-e87228ec3191",
                "applied_lak": 1000, "received_lak": 1000, "verified": True, "reference": "QA"}
    commit = {"command_id": "158e72f4-54ce-4176-9436-f80a63830d81",
              "expected_version": 1, "confirmed": True, "tenders": [transfer]}
    checkout.validate(commit)
    for bad in ({**commit, "confirmed": False}, {**commit, "tenant_id": transfer["tender_id"]},
                {**commit, "tenders": [{**transfer, "verified": False}]}):
        if checkout.is_valid(bad):
            raise AssertionError("The checkout contract accepted an invalid command")
    print("PASS FIN-02 OpenAPI checkout commit fixture and 3 invalid commands", flush=True)

    create = Draft202012Validator({
        "$ref": "#/components/schemas/CheckoutCreate",
        "components": openapi["components"],
    }, format_checker=FormatChecker())
    base = {"command_id": commit["command_id"], "checkout_id": transfer["tender_id"],
            "expected_version": 1, "register_id": transfer["tender_id"], "shift_id": transfer["tender_id"]}
    fixed = {"policy": {"kind": "fixed", "amount_lak": 35000}, "reason": "QA"}
    percent = {"policy": {"kind": "percent", "rate_bps": 1000, "rounding": "half_up"}, "reason": "QA"}
    for valid in (base, {**base, "discount": fixed}, {**base, "discount": percent}):
        create.validate(valid)
    for invalid in (
        {**fixed, "policy": {"kind": "fixed", "amount_lak": -1}},
        {**percent, "policy": {"kind": "percent", "rate_bps": 10001, "rounding": "half_up"}},
        {**percent, "policy": {"kind": "percent", "rate_bps": 1000}},
        {**percent, "policy": {"kind": "percent", "rate_bps": 1000, "rounding": "floor"}},
        {**fixed, "reason": ""},
    ):
        if create.is_valid({**base, "discount": invalid}):
            raise AssertionError("The checkout contract accepted an invalid discount")
    print("PASS FIN-02 OpenAPI fixed/percent checkout discount and 5 invalid variants", flush=True)

    create_register = Draft202012Validator({"$ref":"#/components/schemas/RegisterCreate",
        "components":openapi["components"]}, format_checker=FormatChecker())
    reg = {"command_id":"158e72f4-54ce-4176-9436-f80a63830d81",
           "id":"a72e4985-b34c-4a94-932d-e87228ec3191","name":"QA register"}
    create_register.validate(reg)
    if create_register.is_valid({**reg,"receipt_series_id":reg["id"]}) or create_register.is_valid({**reg,"name":""}):
        raise AssertionError("Register create accepted invalid settings")
    print("PASS Owner register OpenAPI create and two invalid variants", flush=True)

    bind = Draft202012Validator({"$ref":"#/components/schemas/DeviceRegisterEdit",
        "components":openapi["components"]}, format_checker=FormatChecker())
    binding_command = {"command_id":reg["command_id"],"expected_version":1,"register_id":reg["id"]}
    bind.validate(binding_command)
    bind.validate({**binding_command,"register_id":None})
    if bind.is_valid({k:v for k,v in binding_command.items() if k!="register_id"}) or bind.is_valid({**binding_command,"expected_version":0}):
        raise AssertionError("Binding accepted missing target or invalid version")
    print("PASS assigned/unassigned register binding contract and 2 invalid variants", flush=True)

    business = Draft202012Validator({"$ref":"#/components/schemas/OwnerBusinessPage",
        "components":openapi["components"]},format_checker=FormatChecker())
    stores = Draft202012Validator({"$ref":"#/components/schemas/OwnerBusinessStorePage",
        "components":openapi["components"]},format_checker=FormatChecker())
    business_row = {"id":reg["id"],"name":"QA Business","default_locale":"lo"}
    store_row = {"id":reg["id"],"name":"QA Store","currency":"LAK","timezone":"Asia/Vientiane","day_cutoff":"04:00:00"}
    def page(row):
        return {"request_id":reg["command_id"],"data":{"items":[row],"next_after":None}}
    business.validate(page(business_row))
    stores.validate(page(store_row))
    assert not business.is_valid(page({**business_row,"default_locale":"fr"}))
    assert not business.is_valid(page({**business_row,"user_email":"fixture@example.test"}))
    assert not stores.is_valid(page({**store_row,"currency":"USD"}))
    assert not stores.is_valid(page({**store_row,"owner_id":reg["id"]}))
    print("PASS Owner business/branch selector responses and 4 invalid variants",flush=True)
    provision = Draft202012Validator({"$ref":"#/components/schemas/OwnerBusinessCreate",
        "components":openapi["components"]},format_checker=FormatChecker())
    setup={"command_id":reg["command_id"],"business_name":"QA business","branch_name":"QA branch",
           "owner_name":"QA Owner","register_name":"QA register","default_locale":"lo",
           "timezone":"Asia/Vientiane","day_cutoff":"04:00"}
    provision.validate(setup)
    assert not provision.is_valid({**setup,"tenant_id":reg["id"]})
    assert not provision.is_valid({**setup,"role":"OWNER"})
    assert not provision.is_valid({**setup,"day_cutoff":"24:00"})
    assert not provision.is_valid({**setup,"default_locale":"fr"})
    print("PASS Owner business provisioning request and 4 invalid variants",flush=True)
    branch = Draft202012Validator({"$ref":"#/components/schemas/OwnerBranchCreate",
        "components":openapi["components"]},format_checker=FormatChecker())
    branch_setup={k:setup[k] for k in ("command_id","branch_name","register_name","timezone","day_cutoff")}
    branch_setup["tenant_id"]=reg["id"]
    branch.validate(branch_setup)
    assert not branch.is_valid({**branch_setup,"store_id":reg["id"]})
    assert not branch.is_valid({**branch_setup,"membership_id":reg["id"]})
    assert not branch.is_valid({**branch_setup,"day_cutoff":"24:00"})
    print("PASS Owner branch provisioning request and 3 invalid variants",flush=True)
    profile = Draft202012Validator({"$ref":"#/components/schemas/StoreProfileEdit",
        "components":openapi["components"]},format_checker=FormatChecker())
    profile_edit={"command_id":reg["command_id"],"expected_version":1,"name":"QA Branch",
        "timezone":"Asia/Vientiane","day_cutoff":"04:00:00"}
    profile.validate(profile_edit)
    assert not profile.is_valid({**profile_edit,"status":"INACTIVE"})
    assert not profile.is_valid({**profile_edit,"expected_version":0})
    assert not profile.is_valid({**profile_edit,"day_cutoff":"25:00"})
    print("PASS selected store profile contract and 3 invalid variants",flush=True)
    settings = Draft202012Validator({"$ref":"#/components/schemas/StoreSettingsEdit",
        "components":openapi["components"]},format_checker=FormatChecker())
    setting_edit={"command_id":reg["command_id"],"expected_version":0,"theme":"DARK","operating_days":[5,6,7]}
    settings.validate(setting_edit)
    assert not settings.is_valid({**setting_edit,"theme":"arbitrary"})
    assert not settings.is_valid({**setting_edit,"operating_days":[5,5]})
    assert not settings.is_valid({**setting_edit,"operating_days":[0,8]})
    assert not settings.is_valid({**setting_edit,"tax_profile":"unapproved"})
    print("PASS typed store settings and 4 invalid variants",flush=True)

    modules = Draft202012Validator({"$ref":"#/components/schemas/OwnerModulePageEnvelope",
        "components":openapi["components"]},format_checker=FormatChecker())
    module_row = {"module_key":"qa-module","enabled":True,"limits":{}}
    modules.validate(page(module_row))
    modules.validate({"request_id":reg["command_id"],"data":{"items":[],"next_after":None}})
    assert not modules.is_valid(page({**module_row,"tenant_id":reg["id"]}))
    assert not modules.is_valid(page({**module_row,"enabled":"true"}))
    assert not modules.is_valid(page({**module_row,"limits":[]}))
    assert not modules.is_valid(page({**module_row,"module_key":""}))
    print("PASS read-only module metadata response and 4 invalid variants",flush=True)
    policy = Draft202012Validator({"$ref":"#/components/schemas/OwnerCatalogPolicyEnvelope",
        "components":openapi["components"]},format_checker=FormatChecker())
    hint={"state":"READY","new_configuration_allowed":True,
          "availability_requires_catalog_entitlement":False,
          "media_requires_recent_mfa":True,"exact_replay_requires_current_authority":True}
    def policy_response(row):
        return {"request_id":reg["command_id"],"data":row}
    policy.validate(policy_response(hint))
    for state in ("MISSING","DISABLED","UNREVIEWED_LIMITS"):
        policy.validate(policy_response({**hint,"state":state,"new_configuration_allowed":False}))
    assert not policy.is_valid(policy_response({**hint,"state":"DISABLED"}))
    assert not policy.is_valid(policy_response({**hint,"new_configuration_allowed":False}))
    assert not policy.is_valid(policy_response({**hint,"state":"PREMIUM"}))
    assert not policy.is_valid(policy_response({**hint,"availability_requires_catalog_entitlement":True}))
    assert not policy.is_valid(policy_response({**hint,"media_requires_recent_mfa":False}))
    print("PASS owner catalog policy hint and 5 invalid variants",flush=True)


    audit = Draft202012Validator({"$ref":"#/components/schemas/OwnerAuditPageEnvelope",
        "components":openapi["components"]},format_checker=FormatChecker())
    audit_row = {"id":reg["id"],"actor_id":None,"device_id":None,"action":"qa.action",
                 "target_type":"QA","target_id":None,"request_id":reg["command_id"],
                 "created_at":"2026-12-30T12:00:00.000000Z"}
    audit.validate(page(audit_row))
    assert not audit.is_valid(page({**audit_row,"after_redacted":{"fixture":"hidden"}}))
    assert not audit.is_valid(page({**audit_row,"reason":"hidden"}))
    assert not audit.is_valid(page({**audit_row,"created_at":"bad"}))
    assert not audit.is_valid(page({**audit_row,"action":""}))
    print("PASS selected-store audit metadata response and 4 invalid variants",flush=True)
    detail = Draft202012Validator({"$ref":"#/components/schemas/OwnerAuditDetailEnvelope",
        "components":openapi["components"]},format_checker=FormatChecker())
    detail_row={"request_id":reg["command_id"],"data":{"metadata":audit_row,"change":None}}
    detail.validate(detail_row)
    def audit_change(change):
        return {**detail_row, "data": {**detail_row["data"], "change":change}}
    cat={"kind":"catalog_version","before_version":1,"after_version":2}
    register={"kind":"register_state","before_version":None,"after_version":1,
              "before_active":None,"after_active":True}
    detail.validate(audit_change(cat)); detail.validate(audit_change(register))
    assert not detail.is_valid(audit_change({**cat,"reason":"hidden"}))
    assert not detail.is_valid(audit_change({**cat,"after_version":"2"}))
    assert not detail.is_valid(audit_change({**cat,"after_version":9007199254740992}))
    assert not detail.is_valid(audit_change({**register,"after_active":"true"}))
    assert not detail.is_valid(audit_change({"kind":"raw","after_redacted":{}}))
    print("PASS typed audit detail response, metadata-only and 5 invalid variants",flush=True)
    employee_change={"kind":"employee_state","before":None,"after":{"version":1,"role":"STAFF","status":"ACTIVE"}}
    detail.validate(audit_change(employee_change))
    detail.validate(audit_change({"kind":"employee_state","before":{"version":2,"role":"STAFF","status":"INACTIVE"},
                                  "after":{"version":3,"role":"KITCHEN","status":"INACTIVE"}}))
    assert not detail.is_valid(audit_change({**employee_change,"after":{"version":1,"role":"OWNER","status":"ACTIVE"}}))
    assert not detail.is_valid(audit_change({**employee_change,"after":{"version":1,"role":"STAFF","status":"REVOKED"}}))
    assert not detail.is_valid(audit_change({**employee_change,"after":{"version":1,"role":"STAFF","status":"ACTIVE","display_name":"hidden"}}))
    print("PASS typed employee audit response and 3 invalid variants",flush=True)



    employee_stations = Draft202012Validator({"$ref":"#/components/schemas/EmployeeStationEdit",
        "components":openapi["components"]},format_checker=FormatChecker())
    station_edit={"command_id":reg["command_id"],"expected_permission_epoch":1,"station_ids":[reg["id"]],
                  "station_versions":[{"station_id":reg["id"],"expected_version":1}]}
    employee_stations.validate(station_edit)
    assert not employee_stations.is_valid({**station_edit,"store_id":reg["id"]})
    assert not employee_stations.is_valid({**station_edit,"expected_permission_epoch":0})
    assert not employee_stations.is_valid({**station_edit,"station_ids":[reg["id"],reg["id"]]})
    assert not employee_stations.is_valid({**station_edit,"station_versions":[{"station_id":reg["id"],"expected_version":0}]})
    print("PASS employee station assignment contract and 4 invalid variants",flush=True)


    receipts = Draft202012Validator({"$ref":"#/components/schemas/ReceiptPageEnvelope",
        "components":openapi["components"]},format_checker=FormatChecker())
    receipt_row={"receipt_id":reg["id"],"series_id":reg["id"],"receipt_no":1,
                 "ticket_id":reg["id"],"business_date":"2026-12-30",
                 "committed_at":"2026-12-30T12:00:00.000000Z","currency":"LAK",
                 "subtotal_lak":1000,"discount_lak":100,"tax_lak":0,"total_lak":900}
    receipts.validate(page(receipt_row))
    assert not receipts.is_valid(page({**receipt_row,"currency":"USD"}))
    assert not receipts.is_valid(page({**receipt_row,"total_lak":-1}))
    assert not receipts.is_valid(page({**receipt_row,"receipt_no":0}))
    assert not receipts.is_valid(page({**receipt_row,"settlement":{}}))
    print("PASS immutable receipt history summary and 4 invalid variants",flush=True)




    media_saved=Draft202012Validator({"$ref":"#/components/schemas/ProductMediaSaved",
        "components":openapi["components"]},format_checker=FormatChecker())
    media_link=Draft202012Validator({"$ref":"#/components/schemas/ProductThumbnailLink",
        "components":openapi["components"]},format_checker=FormatChecker())
    key=f"tenants/{reg['id']}/products/{reg['id']}/assets/{reg['command_id']}/thumbnail.jpg"
    media_saved.validate({"id":reg["id"],"version":2,"image_key":key})
    link={"image_key":key,"url":"https://media.example.test/fixture","expires_in":60}
    media_link.validate(link)
    assert not media_link.is_valid({**link,"expires_in":3600})
    assert not media_link.is_valid({**link,"original_url":"https://media.example.test/original"})
    assert not media_saved.is_valid({"id":reg["id"],"version":0,"image_key":key})
    assert not media_link.is_valid({**link,"image_key":"https://media.example.test/unmanaged"})
    print("PASS private product media response contracts and 4 invalid variants",flush=True)

    product_list = openapi["paths"]["/v1/products"]["get"]
    inline_filters = {param["name"]: param for param in product_list["parameters"] if "name" in param}
    assert set(inline_filters) == {"query", "category_id", "archived", "available", "sort", "order"}
    assert all(param["in"] == "query" and not param.get("required") for param in inline_filters.values())
    filters = Draft202012Validator({"type": "object", "additionalProperties": False,
        "properties": {name: param["schema"] for name, param in inline_filters.items()}},
        format_checker=FormatChecker())
    filters.validate({})
    filters.validate({"query": "ປີກ 100%_ ชา", "category_id": reg["id"], "archived": True, "available": False})
    filters.validate({"query": "ກ" * 100})
    for sort in ("id", "name", "sku", "price"):
        for order in ("asc", "desc"):
            filters.validate({"sort": sort, "order": order})
    for bad in ({"query": "ກ" * 101}, {"category_id": "00000000-0000-0000-0000-000000000000"},
                {"available": "sold-out"}, {"store_id": reg["id"]},
                {"sort": "unsupported"}, {"order": "unsupported"}):
        assert not filters.is_valid(bad)
    print("PASS MGT-01 optional product list filters/sort, literal multilingual search and 6 invalid variants",flush=True)

    employee = Draft202012Validator({"$ref":"#/components/schemas/EmployeeCreate","components":openapi["components"]},
                                    format_checker=FormatChecker())
    example_employee = {"id":"a72e4985-b34c-4a94-932d-e87228ec3191",
        "command_id":"158e72f4-54ce-4176-9436-f80a63830d81","display_name":"QA employee","role":"STAFF"}
    employee.validate(example_employee)
    employee.validate({**example_employee,"role":"KITCHEN"})
    for invalid in ({**example_employee,"role":"OWNER"},{**example_employee,"user_id":example_employee["id"]},
                    {**example_employee,"display_name":""}):
        if employee.is_valid(invalid): raise AssertionError("Employee create accepted invalid role/identity/name")
    print("PASS employee Staff/Kitchen contracts and 3 invalid variants",flush=True)

    employee_edit=Draft202012Validator({"$ref":"#/components/schemas/EmployeeEdit","components":openapi["components"]},
        format_checker=FormatChecker())
    transition={"command_id":example_employee["command_id"],"expected_version":2,"display_name":"QA employee",
                "status":"INACTIVE","role":"KITCHEN"}
    employee_edit.validate(transition)
    employee_edit.validate({k:v for k,v in transition.items() if k!="role"})
    assert not employee_edit.is_valid({**transition,"role":"OWNER"})
    print("PASS optional Staff/Kitchen role transition contract; Owner rejected",flush=True)

    scoped_edit={**transition,"affected_store_ids":[example_employee["id"]]}
    employee_edit.validate(scoped_edit)
    assert not employee_edit.is_valid({**scoped_edit,"affected_store_ids":[]})
    assert not employee_edit.is_valid({**scoped_edit,"affected_store_ids":[example_employee["id"],example_employee["id"]]})
    print("PASS explicit active-store employee edit contract; invalid empty/duplicate scope rejected",flush=True)

    invitation=Draft202012Validator({"$ref":"#/components/schemas/OwnerInvitationIssue","components":openapi["components"]},
                                   format_checker=FormatChecker())
    invitation.validate({"email":"qa-owner@example.test"})
    assert not invitation.is_valid({"email":"not email"})
    assert not invitation.is_valid({"email":"qa-owner@example.test","role":"OWNER"})
    accept=Draft202012Validator({"$ref":"#/components/schemas/OwnerInvitationAccept","components":openapi["components"]},
                                format_checker=FormatChecker())
    accept.validate({"code":"A"*43,"display_name":"QA co-owner"})
    assert not accept.is_valid({"code":"A"*4,"display_name":"QA co-owner"})
    assert not accept.is_valid({"code":"A"*43,"display_name":"QA co-owner","tenant_id":example_employee["id"]})
    print("PASS owner invitation contracts; invalid recipient/code and caller-provided privilege fields rejected",flush=True)

    assignment=Draft202012Validator({"$ref":"#/components/schemas/EmployeeStoreAssignmentEdit","components":openapi["components"]},
                                    format_checker=FormatChecker())
    assignment_body={"command_id":example_employee["command_id"],"expected_version":0,"active":True}
    assignment.validate(assignment_body)
    assignment.validate({**assignment_body,"expected_version":1,"active":False})
    for invalid in ({**assignment_body,"role":"OWNER"},{**assignment_body,"expected_version":-1},
                    {**assignment_body,"active":"true"}):
        assert not assignment.is_valid(invalid)
    print("PASS branch assignment lifecycle contract and 3 invalid variants",flush=True)

    permissions=Draft202012Validator(
        {"$ref":"#/components/schemas/EmployeePermissionsEdit","components":openapi["components"]},
        format_checker=FormatChecker())
    permission_body={"command_id":example_employee["command_id"],"expected_permission_epoch":1,
        "overrides":[{"permission_key":"payment.collect","allowed":True,"amount_limit_lak":1000},
                     {"permission_key":"ticket.append","allowed":False}]}
    permissions.validate(permission_body)
    permissions.validate({**permission_body,"overrides":[]})
    for override in (
        {"permission_key":"payment.refund","allowed":True},
        {"permission_key":"ticket.append","allowed":True,"amount_limit_lak":1000},
        {"permission_key":"payment.collect","allowed":False,"amount_limit_lak":1000},
        {"permission_key":"payment.collect","allowed":True,"amount_limit_lak":-1},
    ):
        assert not permissions.is_valid({**permission_body,"overrides":[override]})
    print("PASS Staff override contracts and 4 invalid variants",flush=True)

    bulk=Draft202012Validator({"$ref":"#/components/schemas/BulkProductUpdate","components":openapi["components"]},
                             format_checker=FormatChecker())
    body={"command_id":"158e72f4-54ce-4176-9436-f80a63830d81",
          "rows":[{"id":"a72e4985-b34c-4a94-932d-e87228ec3191","expected_version":1}],
          "patch":{"base_price_lak":12345}}
    bulk.validate(body)
    for invalid in ({**body,"rows":[]},{**body,"patch":{}},
                    {**body,"patch":{"archived":None}},
                    {**body,"patch":{"base_price_lak":-1}},
                    {**body,"patch":{"name":"must use individual editor"}}):
        assert not bulk.is_valid(invalid)
    bulk.validate({**body,"rows":[{**body["rows"][0],"expected_version":0}],
                   "patch":{"branch_price":{"kind":"base"},"available":False}})
    for invalid in ({**body,"patch":{"branch_price":{"kind":"override","price_lak":-1}}},
                    {**body,"patch":{"base_price_lak":1000,"available":False}},
                    {**body,"rows":[{**body["rows"][0],"expected_version":0}]}):
        assert not bulk.is_valid(invalid)
    target={"tenant_id":"ecbd2079-7de6-4120-828b-943fcd1d0b15","store_id":"d1599720-7cbb-455a-aa7e-36d66e6dbfec"}
    scoped={**body,"expected_scope":target,"patch":{"available":False}}
    bulk.validate(scoped)
    for invalid in ({**body,"expected_scope":target},
                    {**scoped,"expected_scope":{"tenant_id":target["tenant_id"]}},
                    {**scoped,"expected_scope":{**target,"store_id":"00000000-0000-0000-0000-000000000000"}},
                    {**scoped,"expected_scope":{**target,"extra":"not accepted"}}):
        assert not bulk.is_valid(invalid)
    print("PASS atomic shared/branch product bulk update contracts, explicit branch scope and 12 invalid variants",flush=True)

    schema = json.loads(EVENT_FILE.read_text())
    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    example = {
        "event_id": "09f2b60f-8aae-4d72-8406-47595b6b57a8",
        "cursor": 1,
        "aggregate_id": "f0a566f8-b7e5-4c40-aa27-5c80c299a3fc",
        "aggregate_version": 1,
        "type": "synthetic.unconstrained",
        "schema_version": 1,
        "occurred_at": "2026-12-27T00:00:00Z",
        "audience": {},
        "payload": {},
    }
    validator.validate(example)
    catalog = {
        **example,
        "type": "catalog.updated",
        "aggregate_version": 2,
        "audience": {"roles": ["OWNER", "STAFF"], "capability": "catalog.read"},
        "payload": {
            "resource_id": "09f2b60f-8aae-4d72-8406-47595b6b57a8",
            "change": "catalog.branch_price_saved",
            "catalog_version": 2,
            "routing_version": 1,
        },
    }
    validator.validate(catalog)
    ticket_audience = {"roles": ["OWNER", "STAFF"], "capability": "ticket.read_all"}
    ticket_created = {
        **example,
        "type": "ticket.created",
        "aggregate_version": 1,
        "audience": ticket_audience,
        "payload": {
            "ticket_id": "f0a566f8-b7e5-4c40-aa27-5c80c299a3fc",
            "short_id": "#A3FC",
            "name": "ສາລາ 05",
            "round_id": "19f2b60f-8aae-4d72-8406-47595b6b57a8",
            "round_no": 1,
            "added_unit_count": 2,
            "ticket_total_lak": 90000,
        },
    }
    ticket_updated = {
        **example,
        "type": "ticket.updated",
        "aggregate_version": 2,
        "audience": ticket_audience,
        "payload": {
            "change": "round_appended",
            "ticket_id": "f0a566f8-b7e5-4c40-aa27-5c80c299a3fc",
            "short_id": "#A3FC",
            "round_id": "29f2b60f-8aae-4d72-8406-47595b6b57a8",
            "round_no": 2,
            "added_unit_count": 1,
            "ticket_total_lak": 175000,
            "bill_requested": False,
        },
    }
    split_target_first_round = {
        **ticket_updated,
        "payload": {**ticket_updated["payload"], "round_no": 1},
    }
    bill_requested = {
        **ticket_updated,
        "payload": {
            "change": "bill_requested",
            "ticket_id": ticket_created["payload"]["ticket_id"],
            "short_id": "#A3FC",
            "bill_requested": True,
        },
    }
    units_cancelled = {
        **bill_requested,
        "payload": {
            "change": "units_cancelled",
            "ticket_id": ticket_created["payload"]["ticket_id"],
            "short_id": "#A3FC",
            "unit_ids": [example["aggregate_id"]],
            "bill_requested": False,
        },
    }
    ticket_renamed = {
        **example,
        "type": "ticket.renamed",
        "aggregate_version": 3,
        "audience": ticket_audience,
        "payload": {
            "ticket_id": "f0a566f8-b7e5-4c40-aa27-5c80c299a3fc",
            "short_id": "#A3FC",
            "name": "VIP",
        },
    }
    ticket_voided = {
        **ticket_renamed,
        "type": "ticket.voided",
        "payload": {
            "ticket_id": ticket_created["payload"]["ticket_id"],
            "short_id": "#A3FC",
            "status": "VOIDED",
            "voided_unit_count": 2,
            "bill_requested": False,
        },
    }
    station_id = "39f2b60f-8aae-4d72-8406-47595b6b57a8"
    station_audience = {
        "roles": ["OWNER", "STAFF", "KITCHEN"],
        "station_id": station_id,
        "staff_capability": "ticket.read_all",
        "kitchen_capability": "production.read",
    }
    production = {
        **example,
        "aggregate_version": 3,
        "type": "production.ready",
        "audience": station_audience,
        "payload": {
            "job_id": example["aggregate_id"],
            "order_unit_id": "59f2b60f-8aae-4d72-8406-47595b6b57a8",
            "ticket_id": ticket_created["payload"]["ticket_id"],
            "station_id": station_id,
            "status": "READY",
        },
    }
    production_cancelled = {
        **production,
        "type": "production.cancelled",
        "payload": {**production["payload"], "status": "CANCELLED"},
    }
    label = {
        **ticket_renamed,
        "type": "production.ticket_label_changed",
        "audience": station_audience,
        "payload": {**ticket_renamed["payload"], "station_id": station_id},
    }
    merged = {
        **ticket_renamed,
        "type": "ticket.merged",
        "payload": {
            "transfer_id": example["event_id"],
            "source_id": ticket_created["payload"]["ticket_id"],
            "source_version": 2,
            "source_status": "MERGED",
            "target_id": "6af2b60f-8aae-4d72-8406-47595b6b57a8",
            "target_version": 2,
            "unit_ids": [production["payload"]["order_unit_id"]],
            "bill_requested": False,
        },
    }
    split = {**merged, "type": "ticket.split",
             "payload": {**merged["payload"], "source_status": "OPEN", "target_version": 1}}
    transfer_station = {
        **label,
        "type": "production.ticket_units_transferred",
        "payload": {
            "station_id": station_id,
            "from_ticket_id": merged["payload"]["source_id"],
            "to_ticket_id": merged["payload"]["target_id"],
            "from_version": 2,
            "to_version": 2,
            "unit_ids": merged["payload"]["unit_ids"],
            "short_id": "#57A8",
            "name": "VIP",
        },
    }
    station = {
        **example,
        "type": "station.changed",
        "aggregate_id": station_id,
        "audience": station_audience,
        "payload": {"station_id": station_id, "change": "members_updated"},
    }
    checkout_event = {**example, "type": "ticket.checkout_changed", "audience": ticket_audience,
                      "payload": {"ticket_id": example["aggregate_id"], "checkout_id": example["event_id"],
                                  "status": "COMMITTED"}}
    payment_event = {**checkout_event, "type": "payment.committed",
                     "audience": {"roles": ["OWNER", "STAFF"], "capability": "receipt.read"},
                     "payload": {"ticket_id": example["aggregate_id"], "checkout_id": example["event_id"],
                                 "payment_id": example["event_id"], "receipt_id": example["event_id"]}}
    register = {**example, "type": "register.updated",
                "audience": {"roles": ["OWNER"], "capability": "settings.manage"},
                "payload": {"register_id": example["aggregate_id"], "active": True, "version": 1}}
    binding = {**example, "type": "device.register_changed",
               "audience": {"roles": ["OWNER"], "capability": "settings.manage"},
               "payload": {"device_id": example["aggregate_id"], "register_id": None, "version": 2}}
    fixtures = (binding, register, payment_event, checkout_event, ticket_created, ticket_updated, ticket_renamed, bill_requested, production, label, station, ticket_voided, production_cancelled, units_cancelled, merged, split, transfer_station, split_target_first_round)
    for valid in fixtures:
        validator.validate(valid)
    invalid_fixtures = (
        {**payment_event, "audience": ticket_audience},
        {**checkout_event, "audience": station_audience},
        {**checkout_event, "payload": {**checkout_event["payload"], "amount_lak": 1000}},
        {**binding, "audience": {"roles": ["STAFF"], "capability": "settings.manage"}},
        {**binding, "payload": {**binding["payload"], "permission_epoch": 7}},
        {**register, "audience": {"roles": ["STAFF"], "capability": "settings.manage"}},
        {**register, "payload": {**register["payload"], "version": 0}},
        {**register, "payload": {**register["payload"], "receipt_series_id": example["aggregate_id"]}},
        {key: value for key, value in example.items() if key != "cursor"},
        {**example, "event_id": "invalid"},
        {**example, "cursor": 0},
        {**example, "schema_version": 2},
        {**catalog, "audience": {"roles": ["KITCHEN"], "capability": "catalog.read"}},
        {**catalog, "payload": {**catalog["payload"], "price_lak": 1000}},
        {**ticket_created, "audience": {"roles": ["OWNER", "STAFF", "KITCHEN"], "capability": "ticket.read_all"}},
        {**ticket_created, "payload": {**ticket_created["payload"], "round_no": 2}},
        {**ticket_updated, "audience": {"roles": ["KITCHEN"], "capability": "ticket.read_all"}},
        {**ticket_updated, "payload": {**ticket_updated["payload"], "bill_requested": True}},
        {**bill_requested, "payload": {**bill_requested["payload"], "bill_requested": False}},
        {**bill_requested, "payload": {**bill_requested["payload"], "round_no": 2}},
        {**merged, "payload": {**merged["payload"], "source_status": "OPEN"}},
        {**split, "payload": {**split["payload"], "target_version": 2}},
        {**transfer_station, "payload": {**transfer_station["payload"], "tax_lak": 1}},
        {**transfer_station, "audience": ticket_audience},
        {**units_cancelled, "payload": {**units_cancelled["payload"], "unit_ids": []}},
        {**units_cancelled, "payload": {**units_cancelled["payload"], "bill_requested": True}},
        {**units_cancelled, "audience": {"roles": ["KITCHEN"], "capability": "ticket.read_all"}},
        {**bill_requested, "audience": {"roles": ["KITCHEN"], "capability": "ticket.read_all"}},
        {**ticket_renamed, "audience": {"roles": ["OWNER", "KITCHEN"], "capability": "ticket.read_all"}},
        {**ticket_renamed, "payload": {**ticket_renamed["payload"], "ticket_total_lak": 90000}},
        {**ticket_voided, "payload": {**ticket_voided["payload"], "status": "CLOSED"}},
        {**ticket_voided, "audience": station_audience},
        {**production_cancelled, "payload": {**production_cancelled["payload"], "status": "SERVED"}},
        {**production_cancelled, "payload": {**production_cancelled["payload"], "reason": "financial note"}},
        {**production, "audience": ticket_audience},
        {**production, "payload": {**production["payload"], "status": "WAITING"}},
        {**production, "payload": {**production["payload"], "price_lak": 1000}},
        {**label, "payload": {**label["payload"], "discount_lak": 200}},
        {**station, "payload": {**station["payload"], "membership_ids": []}},
    )
    for invalid in invalid_fixtures:
        if validator.is_valid(invalid):
            raise AssertionError("The event schema accepted an invalid example")
    print(f"PASS event envelope schema, {len(fixtures) + 2} valid fixtures and {len(invalid_fixtures)} invalid fixtures", flush=True)


def check_http(openapi, address, path, expected_status, expected_value):
    try:
        response = urlopen(f"http://{address}{path}", timeout=8)
    except HTTPError as error:
        response = error
    with response:
        if response.status != expected_status:
            raise AssertionError(
                f"{path}: expected HTTP {expected_status}, got {response.status}"
            )
        if response.headers.get_content_type() != "application/json":
            raise AssertionError(f"{path}: expected a JSON response")
        validate_response(openapi, path, response.status, json.load(response), expected_value)
    print(f"PASS {path} HTTP {expected_status} {expected_value}", flush=True)


def check_postgres(openapi, binary):
    project = f"pos-fnd-{uuid4().hex[:12]}"
    compose_command = ["docker", "compose", "-p", project, "-f", str(COMPOSE_FILE)]
    # Rootless Docker can assign a different random port after stop/start.
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    env = {**os.environ, "POS_POSTGRES_PORT": str(port)}

    def compose(*args, capture_output=False):
        return subprocess.run(
            [*compose_command, *args],
            check=True,
            capture_output=capture_output,
            env=env,
            text=True,
            timeout=120,
        ).stdout

    try:
        compose("config", "-q")
        compose("up", "-d", "--wait", "--wait-timeout", "60")
        address = compose("port", "postgres", "5432", capture_output=True).strip()
        if not address.startswith("127.0.0.1:"):
            raise AssertionError(f"PostgreSQL expected loopback binding, got {address}")
        role_flags = compose(
            "exec", "-T", "-e", "PGPASSWORD=pos_health", "postgres",
            "psql", "-h", "127.0.0.1", "-U", "pos_health", "-d", "pos_dev", "-Atqc",
            "SELECT current_user, rolsuper, rolbypassrls, current_setting('server_version_num') "
            "FROM pg_roles WHERE rolname = current_user",
            capture_output=True,
        ).strip()
        role, superuser, bypassrls, version = role_flags.split("|")
        if (role, superuser, bypassrls, version) != ("pos_health", "f", "f", "170012"):
            raise AssertionError(f"Unexpected PostgreSQL role or version: {role_flags}")
        print("PASS PostgreSQL 17.12; local probe role lacks SUPERUSER and BYPASSRLS", flush=True)

        api_env = {
            **os.environ,
            "POS_BIND_ADDR": "127.0.0.1:0",
            "DATABASE_URL": f"postgresql://pos_health:pos_health@{address}/pos_dev?sslmode=disable",
        }
        with subprocess.Popen(
            [str(binary.resolve())], env=api_env, stdout=subprocess.PIPE, text=True
        ) as api:
            try:
                if not select.select([api.stdout], [], [], 10)[0]:
                    raise AssertionError("API startup timed out")
                started = api.stdout.readline().strip()
                if not started.startswith("Listening on 127.0.0.1:"):
                    raise AssertionError(f"API did not start: {started}")
                api_address = started.removeprefix("Listening on ")

                check_http(openapi, api_address, *HEALTH_CASES[0])
                check_http(openapi, api_address, *HEALTH_CASES[1])
                compose("stop", "postgres")
                check_http(openapi, api_address, *HEALTH_CASES[2])
                check_http(openapi, api_address, *HEALTH_CASES[0])
                compose("up", "-d", "--wait", "--wait-timeout", "60")
                check_http(openapi, api_address, *HEALTH_CASES[1])
            finally:
                api.terminate()
                api.wait(timeout=10)
    finally:
        compose("down", "--volumes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite", choices=("contracts", "postgres"))
    parser.add_argument("--binary", type=Path, default=ROOT / "server/target/debug/pos-api")
    args = parser.parse_args()

    openapi = yaml.safe_load(OPENAPI_FILE.read_text())
    if args.suite == "contracts":
        check_contracts(openapi)
    else:
        check_postgres(openapi, args.binary)


if __name__ == "__main__":
    main()
