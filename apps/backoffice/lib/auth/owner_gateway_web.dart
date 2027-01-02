import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as browser;

import 'owner_business_catalog.dart';
import '../settings/owner_branch_settings.dart';
import '../employees/owner_employee_roster.dart';
import '../registers/owner_register_inventory.dart';
import '../stations/owner_station_inventory.dart';
import '../stations/owner_station_routes.dart';
import '../catalog/owner_catalog_configuration.dart';
import '../products/owner_product_catalog.dart';
import '../products/owner_bulk_availability.dart';
import '../products/owner_product_detail.dart';
import '../products/owner_product_route.dart';
import 'owner_gateway.dart';

@JS('PublicKeyCredential.parseCreationOptionsFromJSON')
external browser.PublicKeyCredentialCreationOptions _creationOptions(
  JSObject options,
);

@JS('PublicKeyCredential.parseRequestOptionsFromJSON')
external browser.PublicKeyCredentialRequestOptions _requestOptions(
  JSObject options,
);

extension type _CredentialJson(JSObject _) implements JSObject {
  external JSObject toJSON();
}

OwnerGateway? createOwnerGateway() =>
    browser.window.isSecureContext &&
        browser.window.location.protocol == 'https:'
    ? _BrowserOwnerGateway()
    : null;

final class _BrowserOwnerGateway
    implements
        OwnerGateway,
        OwnerProductReader,
        OwnerStoreProfileReader,
        OwnerBranchSettingsReader,
        OwnerRegisterInventoryReader,
        OwnerEmployeeRosterReader,
        OwnerStationInventoryReader,
        OwnerStationRoutesReader,
        OwnerBulkAvailabilityWriter,
        OwnerBulkBranchPriceWriter,
        OwnerProductDetailReader,
        OwnerProductRouteReader,
        OwnerProductPageRouteReader,
        OwnerCatalogConfigurationReader,
        OwnerModifierGroupDetailReader {
  static const _signOutIntent = 'pos.owner.sign-out-pending.v1';

  @override
  bool get signOutPending {
    try {
      return browser.window.sessionStorage.getItem(_signOutIntent) != null;
    } catch (_) {
      throw const OwnerAuthFailure(OwnerAuthIssue.storageUnavailable);
    }
  }

  @override
  Future<OwnerIdentity> identity() async => _identity(await _request('/v1/me'));

  @override
  Future<OwnerLoginStep> signIn(String email, String password) async {
    final data = await _request(
      '/v1/auth/login',
      body: {'email': email, 'password': password},
    );
    final login = _text(data['login']);
    return switch (data['status']) {
      'passkey_setup_required' => OwnerSetup(login),
      'mfa_required' => OwnerAssertion(login, _publicKey(data)),
      _ => throw const OwnerAuthFailure(OwnerAuthIssue.unavailable),
    };
  }

  @override
  Future<OwnerEnrollment> startEnrollment(OwnerSetup setup, String code) async {
    final data = await _request(
      '/v1/auth/mfa/enroll/start',
      body: {'login': setup.login, 'code': code},
    );
    return OwnerEnrollment(_text(data['registration']), _publicKey(data));
  }

  @override
  Future<void> enrollPasskey(OwnerEnrollment enrollment) async {
    final credential = await _credential(() {
      return browser.window.navigator.credentials
          .create(
            browser.CredentialCreationOptions(
              publicKey: _creationOptions(
                enrollment.options.jsify()! as JSObject,
              ),
            ),
          )
          .toDart;
    });
    final data = await _request(
      '/v1/auth/mfa/enroll/complete',
      body: {'registration': enrollment.registration, 'credential': credential},
    );
    _expectStatus(data, 'passkey_enrolled');
  }

  @override
  Future<void> verifyPasskey(OwnerAssertion assertion) async {
    final credential = await _credential(() {
      return browser.window.navigator.credentials
          .get(
            browser.CredentialRequestOptions(
              publicKey: _requestOptions(
                assertion.options.jsify()! as JSObject,
              ),
            ),
          )
          .toDart;
    });
    final data = await _request(
      '/v1/auth/mfa/verify',
      body: {'login': assertion.login, 'credential': credential},
    );
    _expectStatus(data, 'signed_in');
  }

  @override
  Future<OwnerBusinessPage> businesses({String? after}) =>
      OwnerBusinessCatalog(_request).businesses(after: after);

  @override
  Future<OwnerStorePage> stores(OwnerBusiness business, {String? after}) =>
      OwnerBusinessCatalog(_request).stores(business, after: after);

  @override
  Future<OwnerIdentity> selectStore(StoreRef store) async => _identity(
    await _request(
      '/v1/auth/select-store',
      body: {'tenant_id': store.tenantId, 'store_id': store.storeId},
    ),
  );

  @override
  Future<void> signOut() async {
    _writeSignOutIntent(true);
    _expectStatus(await _request('/v1/auth/logout', body: {}), 'logged_out');
    _writeSignOutIntent(false);
  }

  void _writeSignOutIntent(bool pending) {
    try {
      final storage = browser.window.sessionStorage;
      if (pending) {
        storage.setItem(_signOutIntent, '1');
      } else {
        storage.removeItem(_signOutIntent);
      }
    } catch (_) {
      throw const OwnerAuthFailure(OwnerAuthIssue.storageUnavailable);
    }
  }

  @override
  Future<String> readSelectedStoreName(StoreRef store) =>
      OwnerBusinessCatalog(_request).readSelectedStoreName(store);

  @override
  Future<BranchProfile> readBranchProfile(StoreRef store) =>
      OwnerBranchSettings(_request).readBranchProfile(store);

  @override
  Future<BranchSettings> readBranchSettings(StoreRef store) =>
      OwnerBranchSettings(_request).readBranchSettings(store);

  @override
  Future<EmployeeRosterPage> readEmployees({String? after}) =>
      OwnerEmployeeRoster(_request).readEmployees(after: after);

  @override
  Future<RegisterInventoryPage> readRegisters({String? after}) =>
      OwnerRegisterInventory(_request).readRegisters(after: after);

  @override
  Future<List<StationInventoryRow>> readStations() =>
      OwnerStationInventory(_requestData).readStations();

  @override
  Future<List<ConfiguredRoute>> readStationRoutes() =>
      OwnerStationRoutes(_request).readStationRoutes();

  @override
  Future<String> readRouteTargetName(ConfiguredRoute route) =>
      OwnerStationRoutes(_request).readRouteTargetName(route);

  @override
  Future<ProductPage> readProducts(ProductQuery query) =>
      OwnerProductCatalog(_request).readProducts(query);

  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) =>
      OwnerProductCatalog(_request).readProductCategories(after: after);

  @override
  Future<void> saveAvailability(BulkAvailabilityCommand command) =>
      OwnerBulkAvailability((path, body) => _requestData(path, body: body))
          .saveAvailability(command);

  @override
  Future<void> saveBranchPrice(BulkBranchPriceCommand command) =>
      OwnerBulkAvailability((path, body) => _requestData(path, body: body))
          .saveBranchPrice(command);

  @override
  Future<ProductSettings> readProductDetail(String id) =>
      OwnerProductDetail(_request).readProductDetail(id);

  @override
  Future<String> readProductCategoryName(String id) =>
      OwnerProductDetail(_request).readProductCategoryName(id);

  @override
  Future<String> readModifierGroupName(String id) =>
      OwnerProductDetail(_request).readModifierGroupName(id);

  @override
  Future<ProductRoutePreview> readProductRoute(
    String productId,
    String categoryId,
  ) => OwnerProductRoute(_request).readProductRoute(productId, categoryId);

  @override
  Future<Map<String, ProductRoutePreview>> readProductPageRoutes(
    List<RoutePageTarget> targets,
  ) => OwnerProductRoute(_request).readProductPageRoutes(targets);

  @override
  Future<CatalogConfigurationPage> readCatalogConfiguration(
    CatalogConfigurationKind kind, {
    String? after,
    int? limit,
  }) =>
      OwnerCatalogConfiguration(_request)
          .readCatalogConfiguration(kind, after: after, limit: limit);

  @override
  Future<ModifierGroupSettings> readModifierGroupDetails(String id) =>
      OwnerCatalogConfiguration(_request).readModifierGroupDetails(id);

  Future<Map<String, Object?>> _request(
    String path, {
    Map<String, Object?>? body,
  }) async => _object(await _requestData(path, body: body));

  Future<Object?> _requestData(
    String path, {
    Map<String, Object?>? body,
  }) async {
    final controller = browser.AbortController();
    final timer = Timer(const Duration(seconds: 12), () => controller.abort());
    final headers = browser.Headers()..set('Accept', 'application/json');
    if (body != null) headers.set('Content-Type', 'application/json');
    try {
      final response = await browser.window
          .fetch(
            path.toJS,
            browser.RequestInit(
              method: body == null ? 'GET' : 'POST',
              headers: headers,
              body: body == null ? null : jsonEncode(body).toJS,
              credentials: 'same-origin',
              mode: 'same-origin',
              cache: 'no-store',
              redirect: 'error',
              signal: controller.signal,
            ),
          )
          .toDart;
      if (!response.ok) {
        throw OwnerAuthFailure(switch (response.status) {
          401 => OwnerAuthIssue.unauthorized,
          400 || 403 || 409 => OwnerAuthIssue.denied,
          429 => OwnerAuthIssue.rateLimited,
          _ => OwnerAuthIssue.unavailable,
        });
      }
      final payload = (await response.text().toDart).toDart;
      if (payload.length > 131072) {
        throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
      }
      return _object(jsonDecode(payload))['data'];
    } on OwnerAuthFailure {
      rethrow;
    } catch (_) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
    } finally {
      timer.cancel();
    }
  }
}

Future<Map<String, Object?>> _credential(
  Future<browser.Credential?> Function() open,
) async {
  try {
    final credential = await open();
    if (credential != null) {
      return _object(_CredentialJson(credential).toJSON().dartify());
    }
  } catch (_) {
    throw const OwnerAuthFailure(OwnerAuthIssue.passkey);
  }
  throw const OwnerAuthFailure(OwnerAuthIssue.passkey);
}

Map<String, Object?> _object(Object? value) {
  if (value is Map) return Map<String, Object?>.from(value);
  throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
}

String _text(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
}

Map<String, Object?> _publicKey(Map<String, Object?> data) =>
    _object(_object(data['options'])['publicKey']);

StoreRef _storeRef(Map<String, Object?> data) =>
    (tenantId: _text(data['tenant_id']), storeId: _text(data['store_id']));

OwnerIdentity _identity(Map<String, Object?> data) {
  final user = _text(data['user_id']);
  return switch (data['status']) {
    'store_selection_required' => OwnerIdentity(user, null),
    'store_selected' when data['role'] == 'OWNER' => OwnerIdentity(
      user,
      _storeRef(data),
    ),
    _ => throw const OwnerAuthFailure(OwnerAuthIssue.unavailable),
  };
}

void _expectStatus(Map<String, Object?> data, String status) {
  if (data['status'] != status) {
    throw const OwnerAuthFailure(OwnerAuthIssue.unavailable);
  }
}
