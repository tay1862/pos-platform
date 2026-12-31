enum OwnerAuthIssue {
  unauthorized,
  denied,
  unavailable,
  storageUnavailable,
  passkey,
  rateLimited,
}

final class OwnerAuthFailure implements Exception {
  const OwnerAuthFailure(this.issue);

  final OwnerAuthIssue issue;
}

typedef StoreRef = ({String tenantId, String storeId});

final class OwnerIdentity {
  const OwnerIdentity(this.userId, this.store);

  final String userId;
  final StoreRef? store;
}

final class OwnerBusiness {
  const OwnerBusiness(this.id, this.name);

  final String id;
  final String name;
}

final class OwnerBusinessPage {
  const OwnerBusinessPage(this.items, this.next);

  final List<OwnerBusiness> items;
  final String? next;
}

final class OwnerStore {
  const OwnerStore(this.id, this.tenantName, this.storeName);

  final StoreRef id;
  final String tenantName;
  final String storeName;
}

final class OwnerStorePage {
  const OwnerStorePage(this.items, this.next);

  final List<OwnerStore> items;
  final String? next;
}

sealed class OwnerLoginStep {
  const OwnerLoginStep(this.login);

  final String login;
}

final class OwnerSetup extends OwnerLoginStep {
  const OwnerSetup(super.login);
}

final class OwnerAssertion extends OwnerLoginStep {
  const OwnerAssertion(super.login, this.options);

  final Map<String, Object?> options;
}

final class OwnerEnrollment {
  const OwnerEnrollment(this.registration, this.options);

  final String registration;
  final Map<String, Object?> options;
}

abstract interface class OwnerGateway {
  bool get signOutPending;
  Future<OwnerIdentity> identity();
  Future<OwnerLoginStep> signIn(String email, String password);
  Future<OwnerEnrollment> startEnrollment(OwnerSetup setup, String code);
  Future<void> enrollPasskey(OwnerEnrollment enrollment);
  Future<void> verifyPasskey(OwnerAssertion assertion);
  Future<OwnerBusinessPage> businesses({String? after});
  Future<OwnerStorePage> stores(OwnerBusiness business, {String? after});
  Future<OwnerIdentity> selectStore(StoreRef store);
  Future<void> signOut();
}
