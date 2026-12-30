use pos_application::catalog::TaxProfile;
use pos_application::finance::{MoneyError, StoredTaxSnapshot, tax_policy_from_profile};
use serde_json::{Value, json};
use uuid::Uuid;

fn profile() -> TaxProfile {
    TaxProfile {
        id: Uuid::from_u128(85),
        name: "Synthetic tax".to_owned(),
        rate_bps: 700,
        inclusive: true,
        rounding_policy: "half_up".to_owned(),
        version: 3,
    }
}

#[test]
fn only_an_empty_object_decodes_as_no_tax() {
    let empty: StoredTaxSnapshot = serde_json::from_str("{}").unwrap();
    assert_eq!(empty.into_tax_policy(), Ok(None));

    let malformed = [
        r#"{"name":"Synthetic tax"}"#,
        r#"{"rate_bps":null}"#,
        r#"{"rate_bps_typo":1000}"#,
        r#"{"inclusive":false}"#,
        "[]",
        "null",
    ];
    let accepted: Vec<_> = malformed
        .iter()
        .filter(|input| serde_json::from_str::<StoredTaxSnapshot>(input).is_ok())
        .collect();
    assert!(
        accepted.is_empty(),
        "accepted malformed snapshots {accepted:?}"
    );
    assert_eq!(
        serde_json::to_value(StoredTaxSnapshot::default()).unwrap(),
        json!({})
    );
}

#[test]
fn reads_the_catalog_snapshot_written_to_order_lines() {
    let profile = profile();
    let snapshot = serde_json::to_value(&profile).unwrap();
    let expected = tax_policy_from_profile(&profile).unwrap();
    let stored = serde_json::from_value::<StoredTaxSnapshot>(snapshot.clone()).unwrap();
    assert_eq!(serde_json::to_value(&stored).unwrap(), snapshot);
    assert_eq!(stored.into_tax_policy(), Ok(Some(expected)));

    let mut without_display_name = snapshot.clone();
    without_display_name.as_object_mut().unwrap().remove("name");
    let stored = serde_json::from_value::<StoredTaxSnapshot>(without_display_name).unwrap();
    assert_eq!(stored.into_tax_policy(), Ok(Some(expected)));

    let mut extra_field = snapshot.clone();
    extra_field["rate_bps_typo"] = json!(1000);
    let mut null_name = snapshot.clone();
    null_name["name"] = Value::Null;
    let mut null_rate = snapshot;
    null_rate["rate_bps"] = Value::Null;
    for malformed in [extra_field, null_name, null_rate] {
        assert!(serde_json::from_value::<StoredTaxSnapshot>(malformed).is_err());
    }
}

#[test]
fn complete_snapshots_still_validate_their_policy_values() {
    let base = serde_json::to_value(profile()).unwrap();
    for (field, value, expected) in [
        ("rate_bps", json!(10001), MoneyError::InvalidBasisPoints),
        ("version", json!(0), MoneyError::InvalidPolicyVersion),
        ("id", json!(Uuid::nil()), MoneyError::InvalidUnitId),
        (
            "rounding_policy",
            json!("unrecognized_policy"),
            MoneyError::UnsupportedRoundingPolicy,
        ),
    ] {
        let mut input = base.clone();
        input[field] = value;
        let stored = serde_json::from_value::<StoredTaxSnapshot>(input).unwrap();
        assert_eq!(stored.into_tax_policy(), Err(expected));
    }
}
