// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class LocalCategories extends Table
    with TableInfo<LocalCategories, LocalCategory> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LocalCategories(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(tenant_id) > 0)',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(store_id) > 0)',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(user_id) > 0)',
  );
  static const VerificationMeta _categoryIdMeta = const VerificationMeta(
    'categoryId',
  );
  late final GeneratedColumn<String> categoryId = GeneratedColumn<String>(
    'category_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(category_id) > 0)',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(name)) > 0)',
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (version > 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    categoryId,
    name,
    version,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_categories';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalCategory> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('category_id')) {
      context.handle(
        _categoryIdMeta,
        categoryId.isAcceptableOrUnknown(data['category_id']!, _categoryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_categoryIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    tenantId,
    storeId,
    userId,
    categoryId,
  };
  @override
  LocalCategory map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalCategory(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      categoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}category_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
    );
  }

  @override
  LocalCategories createAlias(String alias) {
    return LocalCategories(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (tenant_id, store_id, user_id, category_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class LocalCategory extends DataClass implements Insertable<LocalCategory> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String categoryId;
  final String name;
  final int version;
  const LocalCategory({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.categoryId,
    required this.name,
    required this.version,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['category_id'] = Variable<String>(categoryId);
    map['name'] = Variable<String>(name);
    map['version'] = Variable<int>(version);
    return map;
  }

  LocalCategoriesCompanion toCompanion(bool nullToAbsent) {
    return LocalCategoriesCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      categoryId: Value(categoryId),
      name: Value(name),
      version: Value(version),
    );
  }

  factory LocalCategory.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalCategory(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      categoryId: serializer.fromJson<String>(json['category_id']),
      name: serializer.fromJson<String>(json['name']),
      version: serializer.fromJson<int>(json['version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'category_id': serializer.toJson<String>(categoryId),
      'name': serializer.toJson<String>(name),
      'version': serializer.toJson<int>(version),
    };
  }

  LocalCategory copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? categoryId,
    String? name,
    int? version,
  }) => LocalCategory(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    categoryId: categoryId ?? this.categoryId,
    name: name ?? this.name,
    version: version ?? this.version,
  );
  LocalCategory copyWithCompanion(LocalCategoriesCompanion data) {
    return LocalCategory(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      categoryId: data.categoryId.present
          ? data.categoryId.value
          : this.categoryId,
      name: data.name.present ? data.name.value : this.name,
      version: data.version.present ? data.version.value : this.version,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalCategory(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('categoryId: $categoryId, ')
          ..write('name: $name, ')
          ..write('version: $version')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(tenantId, storeId, userId, categoryId, name, version);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalCategory &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.categoryId == this.categoryId &&
          other.name == this.name &&
          other.version == this.version);
}

class LocalCategoriesCompanion extends UpdateCompanion<LocalCategory> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> categoryId;
  final Value<String> name;
  final Value<int> version;
  final Value<int> rowid;
  const LocalCategoriesCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.categoryId = const Value.absent(),
    this.name = const Value.absent(),
    this.version = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalCategoriesCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String categoryId,
    required String name,
    required int version,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       categoryId = Value(categoryId),
       name = Value(name),
       version = Value(version);
  static Insertable<LocalCategory> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? categoryId,
    Expression<String>? name,
    Expression<int>? version,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (categoryId != null) 'category_id': categoryId,
      if (name != null) 'name': name,
      if (version != null) 'version': version,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalCategoriesCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? categoryId,
    Value<String>? name,
    Value<int>? version,
    Value<int>? rowid,
  }) {
    return LocalCategoriesCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      categoryId: categoryId ?? this.categoryId,
      name: name ?? this.name,
      version: version ?? this.version,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (categoryId.present) {
      map['category_id'] = Variable<String>(categoryId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalCategoriesCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('categoryId: $categoryId, ')
          ..write('name: $name, ')
          ..write('version: $version, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class LocalProducts extends Table with TableInfo<LocalProducts, LocalProduct> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LocalProducts(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _productIdMeta = const VerificationMeta(
    'productId',
  );
  late final GeneratedColumn<String> productId = GeneratedColumn<String>(
    'product_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(product_id) > 0)',
  );
  static const VerificationMeta _categoryIdMeta = const VerificationMeta(
    'categoryId',
  );
  late final GeneratedColumn<String> categoryId = GeneratedColumn<String>(
    'category_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _skuMeta = const VerificationMeta('sku');
  late final GeneratedColumn<String> sku = GeneratedColumn<String>(
    'sku',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(sku)) > 0)',
  );
  static const VerificationMeta _skuKeyMeta = const VerificationMeta('skuKey');
  late final GeneratedColumn<String> skuKey = GeneratedColumn<String>(
    'sku_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(sku_key) > 0)',
  );
  static const VerificationMeta _nameLoMeta = const VerificationMeta('nameLo');
  late final GeneratedColumn<String> nameLo = GeneratedColumn<String>(
    'name_lo',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(name_lo)) > 0)',
  );
  static const VerificationMeta _nameEnMeta = const VerificationMeta('nameEn');
  late final GeneratedColumn<String> nameEn = GeneratedColumn<String>(
    'name_en',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _nameThMeta = const VerificationMeta('nameTh');
  late final GeneratedColumn<String> nameTh = GeneratedColumn<String>(
    'name_th',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _searchKeyMeta = const VerificationMeta(
    'searchKey',
  );
  late final GeneratedColumn<String> searchKey = GeneratedColumn<String>(
    'search_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _priceLakMeta = const VerificationMeta(
    'priceLak',
  );
  late final GeneratedColumn<int> priceLak = GeneratedColumn<int>(
    'price_lak',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (price_lak BETWEEN 0 AND 9007199254740991)',
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (version > 0)',
  );
  static const VerificationMeta _stationIdMeta = const VerificationMeta(
    'stationId',
  );
  late final GeneratedColumn<String> stationId = GeneratedColumn<String>(
    'station_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(station_id) > 0)',
  );
  static const VerificationMeta _thumbnailKeyMeta = const VerificationMeta(
    'thumbnailKey',
  );
  late final GeneratedColumn<String> thumbnailKey = GeneratedColumn<String>(
    'thumbnail_key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _availableMeta = const VerificationMeta(
    'available',
  );
  late final GeneratedColumn<int> available = GeneratedColumn<int>(
    'available',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (available IN (0, 1))',
  );
  static const VerificationMeta _archivedMeta = const VerificationMeta(
    'archived',
  );
  late final GeneratedColumn<int> archived = GeneratedColumn<int>(
    'archived',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (archived IN (0, 1))',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    productId,
    categoryId,
    sku,
    skuKey,
    nameLo,
    nameEn,
    nameTh,
    searchKey,
    priceLak,
    version,
    stationId,
    thumbnailKey,
    available,
    archived,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_products';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalProduct> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('product_id')) {
      context.handle(
        _productIdMeta,
        productId.isAcceptableOrUnknown(data['product_id']!, _productIdMeta),
      );
    } else if (isInserting) {
      context.missing(_productIdMeta);
    }
    if (data.containsKey('category_id')) {
      context.handle(
        _categoryIdMeta,
        categoryId.isAcceptableOrUnknown(data['category_id']!, _categoryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_categoryIdMeta);
    }
    if (data.containsKey('sku')) {
      context.handle(
        _skuMeta,
        sku.isAcceptableOrUnknown(data['sku']!, _skuMeta),
      );
    } else if (isInserting) {
      context.missing(_skuMeta);
    }
    if (data.containsKey('sku_key')) {
      context.handle(
        _skuKeyMeta,
        skuKey.isAcceptableOrUnknown(data['sku_key']!, _skuKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_skuKeyMeta);
    }
    if (data.containsKey('name_lo')) {
      context.handle(
        _nameLoMeta,
        nameLo.isAcceptableOrUnknown(data['name_lo']!, _nameLoMeta),
      );
    } else if (isInserting) {
      context.missing(_nameLoMeta);
    }
    if (data.containsKey('name_en')) {
      context.handle(
        _nameEnMeta,
        nameEn.isAcceptableOrUnknown(data['name_en']!, _nameEnMeta),
      );
    } else if (isInserting) {
      context.missing(_nameEnMeta);
    }
    if (data.containsKey('name_th')) {
      context.handle(
        _nameThMeta,
        nameTh.isAcceptableOrUnknown(data['name_th']!, _nameThMeta),
      );
    } else if (isInserting) {
      context.missing(_nameThMeta);
    }
    if (data.containsKey('search_key')) {
      context.handle(
        _searchKeyMeta,
        searchKey.isAcceptableOrUnknown(data['search_key']!, _searchKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_searchKeyMeta);
    }
    if (data.containsKey('price_lak')) {
      context.handle(
        _priceLakMeta,
        priceLak.isAcceptableOrUnknown(data['price_lak']!, _priceLakMeta),
      );
    } else if (isInserting) {
      context.missing(_priceLakMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('station_id')) {
      context.handle(
        _stationIdMeta,
        stationId.isAcceptableOrUnknown(data['station_id']!, _stationIdMeta),
      );
    } else if (isInserting) {
      context.missing(_stationIdMeta);
    }
    if (data.containsKey('thumbnail_key')) {
      context.handle(
        _thumbnailKeyMeta,
        thumbnailKey.isAcceptableOrUnknown(
          data['thumbnail_key']!,
          _thumbnailKeyMeta,
        ),
      );
    }
    if (data.containsKey('available')) {
      context.handle(
        _availableMeta,
        available.isAcceptableOrUnknown(data['available']!, _availableMeta),
      );
    } else if (isInserting) {
      context.missing(_availableMeta);
    }
    if (data.containsKey('archived')) {
      context.handle(
        _archivedMeta,
        archived.isAcceptableOrUnknown(data['archived']!, _archivedMeta),
      );
    } else if (isInserting) {
      context.missing(_archivedMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    tenantId,
    storeId,
    userId,
    productId,
  };
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {tenantId, storeId, userId, skuKey},
  ];
  @override
  LocalProduct map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalProduct(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      productId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_id'],
      )!,
      categoryId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}category_id'],
      )!,
      sku: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sku'],
      )!,
      skuKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sku_key'],
      )!,
      nameLo: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_lo'],
      )!,
      nameEn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_en'],
      )!,
      nameTh: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_th'],
      )!,
      searchKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}search_key'],
      )!,
      priceLak: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}price_lak'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
      stationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}station_id'],
      )!,
      thumbnailKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thumbnail_key'],
      ),
      available: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}available'],
      )!,
      archived: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}archived'],
      )!,
    );
  }

  @override
  LocalProducts createAlias(String alias) {
    return LocalProducts(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (tenant_id, store_id, user_id, product_id)',
    'UNIQUE (tenant_id, store_id, user_id, sku_key)',
    'FOREIGN KEY (tenant_id, store_id, user_id, category_id) REFERENCES local_categories(tenant_id, store_id, user_id, category_id) ON DELETE RESTRICT',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class LocalProduct extends DataClass implements Insertable<LocalProduct> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String productId;
  final String categoryId;
  final String sku;
  final String skuKey;
  final String nameLo;
  final String nameEn;
  final String nameTh;
  final String searchKey;
  final int priceLak;
  final int version;
  final String stationId;
  final String? thumbnailKey;
  final int available;
  final int archived;
  const LocalProduct({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.productId,
    required this.categoryId,
    required this.sku,
    required this.skuKey,
    required this.nameLo,
    required this.nameEn,
    required this.nameTh,
    required this.searchKey,
    required this.priceLak,
    required this.version,
    required this.stationId,
    this.thumbnailKey,
    required this.available,
    required this.archived,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['product_id'] = Variable<String>(productId);
    map['category_id'] = Variable<String>(categoryId);
    map['sku'] = Variable<String>(sku);
    map['sku_key'] = Variable<String>(skuKey);
    map['name_lo'] = Variable<String>(nameLo);
    map['name_en'] = Variable<String>(nameEn);
    map['name_th'] = Variable<String>(nameTh);
    map['search_key'] = Variable<String>(searchKey);
    map['price_lak'] = Variable<int>(priceLak);
    map['version'] = Variable<int>(version);
    map['station_id'] = Variable<String>(stationId);
    if (!nullToAbsent || thumbnailKey != null) {
      map['thumbnail_key'] = Variable<String>(thumbnailKey);
    }
    map['available'] = Variable<int>(available);
    map['archived'] = Variable<int>(archived);
    return map;
  }

  LocalProductsCompanion toCompanion(bool nullToAbsent) {
    return LocalProductsCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      productId: Value(productId),
      categoryId: Value(categoryId),
      sku: Value(sku),
      skuKey: Value(skuKey),
      nameLo: Value(nameLo),
      nameEn: Value(nameEn),
      nameTh: Value(nameTh),
      searchKey: Value(searchKey),
      priceLak: Value(priceLak),
      version: Value(version),
      stationId: Value(stationId),
      thumbnailKey: thumbnailKey == null && nullToAbsent
          ? const Value.absent()
          : Value(thumbnailKey),
      available: Value(available),
      archived: Value(archived),
    );
  }

  factory LocalProduct.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalProduct(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      productId: serializer.fromJson<String>(json['product_id']),
      categoryId: serializer.fromJson<String>(json['category_id']),
      sku: serializer.fromJson<String>(json['sku']),
      skuKey: serializer.fromJson<String>(json['sku_key']),
      nameLo: serializer.fromJson<String>(json['name_lo']),
      nameEn: serializer.fromJson<String>(json['name_en']),
      nameTh: serializer.fromJson<String>(json['name_th']),
      searchKey: serializer.fromJson<String>(json['search_key']),
      priceLak: serializer.fromJson<int>(json['price_lak']),
      version: serializer.fromJson<int>(json['version']),
      stationId: serializer.fromJson<String>(json['station_id']),
      thumbnailKey: serializer.fromJson<String?>(json['thumbnail_key']),
      available: serializer.fromJson<int>(json['available']),
      archived: serializer.fromJson<int>(json['archived']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'product_id': serializer.toJson<String>(productId),
      'category_id': serializer.toJson<String>(categoryId),
      'sku': serializer.toJson<String>(sku),
      'sku_key': serializer.toJson<String>(skuKey),
      'name_lo': serializer.toJson<String>(nameLo),
      'name_en': serializer.toJson<String>(nameEn),
      'name_th': serializer.toJson<String>(nameTh),
      'search_key': serializer.toJson<String>(searchKey),
      'price_lak': serializer.toJson<int>(priceLak),
      'version': serializer.toJson<int>(version),
      'station_id': serializer.toJson<String>(stationId),
      'thumbnail_key': serializer.toJson<String?>(thumbnailKey),
      'available': serializer.toJson<int>(available),
      'archived': serializer.toJson<int>(archived),
    };
  }

  LocalProduct copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? productId,
    String? categoryId,
    String? sku,
    String? skuKey,
    String? nameLo,
    String? nameEn,
    String? nameTh,
    String? searchKey,
    int? priceLak,
    int? version,
    String? stationId,
    Value<String?> thumbnailKey = const Value.absent(),
    int? available,
    int? archived,
  }) => LocalProduct(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    productId: productId ?? this.productId,
    categoryId: categoryId ?? this.categoryId,
    sku: sku ?? this.sku,
    skuKey: skuKey ?? this.skuKey,
    nameLo: nameLo ?? this.nameLo,
    nameEn: nameEn ?? this.nameEn,
    nameTh: nameTh ?? this.nameTh,
    searchKey: searchKey ?? this.searchKey,
    priceLak: priceLak ?? this.priceLak,
    version: version ?? this.version,
    stationId: stationId ?? this.stationId,
    thumbnailKey: thumbnailKey.present ? thumbnailKey.value : this.thumbnailKey,
    available: available ?? this.available,
    archived: archived ?? this.archived,
  );
  LocalProduct copyWithCompanion(LocalProductsCompanion data) {
    return LocalProduct(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      productId: data.productId.present ? data.productId.value : this.productId,
      categoryId: data.categoryId.present
          ? data.categoryId.value
          : this.categoryId,
      sku: data.sku.present ? data.sku.value : this.sku,
      skuKey: data.skuKey.present ? data.skuKey.value : this.skuKey,
      nameLo: data.nameLo.present ? data.nameLo.value : this.nameLo,
      nameEn: data.nameEn.present ? data.nameEn.value : this.nameEn,
      nameTh: data.nameTh.present ? data.nameTh.value : this.nameTh,
      searchKey: data.searchKey.present ? data.searchKey.value : this.searchKey,
      priceLak: data.priceLak.present ? data.priceLak.value : this.priceLak,
      version: data.version.present ? data.version.value : this.version,
      stationId: data.stationId.present ? data.stationId.value : this.stationId,
      thumbnailKey: data.thumbnailKey.present
          ? data.thumbnailKey.value
          : this.thumbnailKey,
      available: data.available.present ? data.available.value : this.available,
      archived: data.archived.present ? data.archived.value : this.archived,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalProduct(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('categoryId: $categoryId, ')
          ..write('sku: $sku, ')
          ..write('skuKey: $skuKey, ')
          ..write('nameLo: $nameLo, ')
          ..write('nameEn: $nameEn, ')
          ..write('nameTh: $nameTh, ')
          ..write('searchKey: $searchKey, ')
          ..write('priceLak: $priceLak, ')
          ..write('version: $version, ')
          ..write('stationId: $stationId, ')
          ..write('thumbnailKey: $thumbnailKey, ')
          ..write('available: $available, ')
          ..write('archived: $archived')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    tenantId,
    storeId,
    userId,
    productId,
    categoryId,
    sku,
    skuKey,
    nameLo,
    nameEn,
    nameTh,
    searchKey,
    priceLak,
    version,
    stationId,
    thumbnailKey,
    available,
    archived,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalProduct &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.productId == this.productId &&
          other.categoryId == this.categoryId &&
          other.sku == this.sku &&
          other.skuKey == this.skuKey &&
          other.nameLo == this.nameLo &&
          other.nameEn == this.nameEn &&
          other.nameTh == this.nameTh &&
          other.searchKey == this.searchKey &&
          other.priceLak == this.priceLak &&
          other.version == this.version &&
          other.stationId == this.stationId &&
          other.thumbnailKey == this.thumbnailKey &&
          other.available == this.available &&
          other.archived == this.archived);
}

class LocalProductsCompanion extends UpdateCompanion<LocalProduct> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> productId;
  final Value<String> categoryId;
  final Value<String> sku;
  final Value<String> skuKey;
  final Value<String> nameLo;
  final Value<String> nameEn;
  final Value<String> nameTh;
  final Value<String> searchKey;
  final Value<int> priceLak;
  final Value<int> version;
  final Value<String> stationId;
  final Value<String?> thumbnailKey;
  final Value<int> available;
  final Value<int> archived;
  final Value<int> rowid;
  const LocalProductsCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.productId = const Value.absent(),
    this.categoryId = const Value.absent(),
    this.sku = const Value.absent(),
    this.skuKey = const Value.absent(),
    this.nameLo = const Value.absent(),
    this.nameEn = const Value.absent(),
    this.nameTh = const Value.absent(),
    this.searchKey = const Value.absent(),
    this.priceLak = const Value.absent(),
    this.version = const Value.absent(),
    this.stationId = const Value.absent(),
    this.thumbnailKey = const Value.absent(),
    this.available = const Value.absent(),
    this.archived = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalProductsCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String productId,
    required String categoryId,
    required String sku,
    required String skuKey,
    required String nameLo,
    required String nameEn,
    required String nameTh,
    required String searchKey,
    required int priceLak,
    required int version,
    required String stationId,
    this.thumbnailKey = const Value.absent(),
    required int available,
    required int archived,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       productId = Value(productId),
       categoryId = Value(categoryId),
       sku = Value(sku),
       skuKey = Value(skuKey),
       nameLo = Value(nameLo),
       nameEn = Value(nameEn),
       nameTh = Value(nameTh),
       searchKey = Value(searchKey),
       priceLak = Value(priceLak),
       version = Value(version),
       stationId = Value(stationId),
       available = Value(available),
       archived = Value(archived);
  static Insertable<LocalProduct> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? productId,
    Expression<String>? categoryId,
    Expression<String>? sku,
    Expression<String>? skuKey,
    Expression<String>? nameLo,
    Expression<String>? nameEn,
    Expression<String>? nameTh,
    Expression<String>? searchKey,
    Expression<int>? priceLak,
    Expression<int>? version,
    Expression<String>? stationId,
    Expression<String>? thumbnailKey,
    Expression<int>? available,
    Expression<int>? archived,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (productId != null) 'product_id': productId,
      if (categoryId != null) 'category_id': categoryId,
      if (sku != null) 'sku': sku,
      if (skuKey != null) 'sku_key': skuKey,
      if (nameLo != null) 'name_lo': nameLo,
      if (nameEn != null) 'name_en': nameEn,
      if (nameTh != null) 'name_th': nameTh,
      if (searchKey != null) 'search_key': searchKey,
      if (priceLak != null) 'price_lak': priceLak,
      if (version != null) 'version': version,
      if (stationId != null) 'station_id': stationId,
      if (thumbnailKey != null) 'thumbnail_key': thumbnailKey,
      if (available != null) 'available': available,
      if (archived != null) 'archived': archived,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalProductsCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? productId,
    Value<String>? categoryId,
    Value<String>? sku,
    Value<String>? skuKey,
    Value<String>? nameLo,
    Value<String>? nameEn,
    Value<String>? nameTh,
    Value<String>? searchKey,
    Value<int>? priceLak,
    Value<int>? version,
    Value<String>? stationId,
    Value<String?>? thumbnailKey,
    Value<int>? available,
    Value<int>? archived,
    Value<int>? rowid,
  }) {
    return LocalProductsCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      productId: productId ?? this.productId,
      categoryId: categoryId ?? this.categoryId,
      sku: sku ?? this.sku,
      skuKey: skuKey ?? this.skuKey,
      nameLo: nameLo ?? this.nameLo,
      nameEn: nameEn ?? this.nameEn,
      nameTh: nameTh ?? this.nameTh,
      searchKey: searchKey ?? this.searchKey,
      priceLak: priceLak ?? this.priceLak,
      version: version ?? this.version,
      stationId: stationId ?? this.stationId,
      thumbnailKey: thumbnailKey ?? this.thumbnailKey,
      available: available ?? this.available,
      archived: archived ?? this.archived,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (productId.present) {
      map['product_id'] = Variable<String>(productId.value);
    }
    if (categoryId.present) {
      map['category_id'] = Variable<String>(categoryId.value);
    }
    if (sku.present) {
      map['sku'] = Variable<String>(sku.value);
    }
    if (skuKey.present) {
      map['sku_key'] = Variable<String>(skuKey.value);
    }
    if (nameLo.present) {
      map['name_lo'] = Variable<String>(nameLo.value);
    }
    if (nameEn.present) {
      map['name_en'] = Variable<String>(nameEn.value);
    }
    if (nameTh.present) {
      map['name_th'] = Variable<String>(nameTh.value);
    }
    if (searchKey.present) {
      map['search_key'] = Variable<String>(searchKey.value);
    }
    if (priceLak.present) {
      map['price_lak'] = Variable<int>(priceLak.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (stationId.present) {
      map['station_id'] = Variable<String>(stationId.value);
    }
    if (thumbnailKey.present) {
      map['thumbnail_key'] = Variable<String>(thumbnailKey.value);
    }
    if (available.present) {
      map['available'] = Variable<int>(available.value);
    }
    if (archived.present) {
      map['archived'] = Variable<int>(archived.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalProductsCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('categoryId: $categoryId, ')
          ..write('sku: $sku, ')
          ..write('skuKey: $skuKey, ')
          ..write('nameLo: $nameLo, ')
          ..write('nameEn: $nameEn, ')
          ..write('nameTh: $nameTh, ')
          ..write('searchKey: $searchKey, ')
          ..write('priceLak: $priceLak, ')
          ..write('version: $version, ')
          ..write('stationId: $stationId, ')
          ..write('thumbnailKey: $thumbnailKey, ')
          ..write('available: $available, ')
          ..write('archived: $archived, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class LocalModifierGroups extends Table
    with TableInfo<LocalModifierGroups, LocalModifierGroup> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LocalModifierGroups(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _productIdMeta = const VerificationMeta(
    'productId',
  );
  late final GeneratedColumn<String> productId = GeneratedColumn<String>(
    'product_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(group_id) > 0)',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(name)) > 0)',
  );
  static const VerificationMeta _minOptionsMeta = const VerificationMeta(
    'minOptions',
  );
  late final GeneratedColumn<int> minOptions = GeneratedColumn<int>(
    'min_options',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (min_options >= 0)',
  );
  static const VerificationMeta _maxOptionsMeta = const VerificationMeta(
    'maxOptions',
  );
  late final GeneratedColumn<int> maxOptions = GeneratedColumn<int>(
    'max_options',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (max_options >= min_options)',
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (version > 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
    name,
    minOptions,
    maxOptions,
    version,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_modifier_groups';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalModifierGroup> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('product_id')) {
      context.handle(
        _productIdMeta,
        productId.isAcceptableOrUnknown(data['product_id']!, _productIdMeta),
      );
    } else if (isInserting) {
      context.missing(_productIdMeta);
    }
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('min_options')) {
      context.handle(
        _minOptionsMeta,
        minOptions.isAcceptableOrUnknown(data['min_options']!, _minOptionsMeta),
      );
    } else if (isInserting) {
      context.missing(_minOptionsMeta);
    }
    if (data.containsKey('max_options')) {
      context.handle(
        _maxOptionsMeta,
        maxOptions.isAcceptableOrUnknown(data['max_options']!, _maxOptionsMeta),
      );
    } else if (isInserting) {
      context.missing(_maxOptionsMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
  };
  @override
  LocalModifierGroup map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalModifierGroup(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      productId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_id'],
      )!,
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      minOptions: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}min_options'],
      )!,
      maxOptions: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}max_options'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
    );
  }

  @override
  LocalModifierGroups createAlias(String alias) {
    return LocalModifierGroups(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (tenant_id, store_id, user_id, product_id, group_id)',
    'FOREIGN KEY (tenant_id, store_id, user_id, product_id) REFERENCES local_products(tenant_id, store_id, user_id, product_id) ON DELETE CASCADE',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class LocalModifierGroup extends DataClass
    implements Insertable<LocalModifierGroup> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String productId;
  final String groupId;
  final String name;
  final int minOptions;
  final int maxOptions;
  final int version;
  const LocalModifierGroup({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.productId,
    required this.groupId,
    required this.name,
    required this.minOptions,
    required this.maxOptions,
    required this.version,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['product_id'] = Variable<String>(productId);
    map['group_id'] = Variable<String>(groupId);
    map['name'] = Variable<String>(name);
    map['min_options'] = Variable<int>(minOptions);
    map['max_options'] = Variable<int>(maxOptions);
    map['version'] = Variable<int>(version);
    return map;
  }

  LocalModifierGroupsCompanion toCompanion(bool nullToAbsent) {
    return LocalModifierGroupsCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      productId: Value(productId),
      groupId: Value(groupId),
      name: Value(name),
      minOptions: Value(minOptions),
      maxOptions: Value(maxOptions),
      version: Value(version),
    );
  }

  factory LocalModifierGroup.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalModifierGroup(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      productId: serializer.fromJson<String>(json['product_id']),
      groupId: serializer.fromJson<String>(json['group_id']),
      name: serializer.fromJson<String>(json['name']),
      minOptions: serializer.fromJson<int>(json['min_options']),
      maxOptions: serializer.fromJson<int>(json['max_options']),
      version: serializer.fromJson<int>(json['version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'product_id': serializer.toJson<String>(productId),
      'group_id': serializer.toJson<String>(groupId),
      'name': serializer.toJson<String>(name),
      'min_options': serializer.toJson<int>(minOptions),
      'max_options': serializer.toJson<int>(maxOptions),
      'version': serializer.toJson<int>(version),
    };
  }

  LocalModifierGroup copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? productId,
    String? groupId,
    String? name,
    int? minOptions,
    int? maxOptions,
    int? version,
  }) => LocalModifierGroup(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    productId: productId ?? this.productId,
    groupId: groupId ?? this.groupId,
    name: name ?? this.name,
    minOptions: minOptions ?? this.minOptions,
    maxOptions: maxOptions ?? this.maxOptions,
    version: version ?? this.version,
  );
  LocalModifierGroup copyWithCompanion(LocalModifierGroupsCompanion data) {
    return LocalModifierGroup(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      productId: data.productId.present ? data.productId.value : this.productId,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      name: data.name.present ? data.name.value : this.name,
      minOptions: data.minOptions.present
          ? data.minOptions.value
          : this.minOptions,
      maxOptions: data.maxOptions.present
          ? data.maxOptions.value
          : this.maxOptions,
      version: data.version.present ? data.version.value : this.version,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalModifierGroup(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('groupId: $groupId, ')
          ..write('name: $name, ')
          ..write('minOptions: $minOptions, ')
          ..write('maxOptions: $maxOptions, ')
          ..write('version: $version')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
    name,
    minOptions,
    maxOptions,
    version,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalModifierGroup &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.productId == this.productId &&
          other.groupId == this.groupId &&
          other.name == this.name &&
          other.minOptions == this.minOptions &&
          other.maxOptions == this.maxOptions &&
          other.version == this.version);
}

class LocalModifierGroupsCompanion extends UpdateCompanion<LocalModifierGroup> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> productId;
  final Value<String> groupId;
  final Value<String> name;
  final Value<int> minOptions;
  final Value<int> maxOptions;
  final Value<int> version;
  final Value<int> rowid;
  const LocalModifierGroupsCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.productId = const Value.absent(),
    this.groupId = const Value.absent(),
    this.name = const Value.absent(),
    this.minOptions = const Value.absent(),
    this.maxOptions = const Value.absent(),
    this.version = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalModifierGroupsCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String productId,
    required String groupId,
    required String name,
    required int minOptions,
    required int maxOptions,
    required int version,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       productId = Value(productId),
       groupId = Value(groupId),
       name = Value(name),
       minOptions = Value(minOptions),
       maxOptions = Value(maxOptions),
       version = Value(version);
  static Insertable<LocalModifierGroup> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? productId,
    Expression<String>? groupId,
    Expression<String>? name,
    Expression<int>? minOptions,
    Expression<int>? maxOptions,
    Expression<int>? version,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (productId != null) 'product_id': productId,
      if (groupId != null) 'group_id': groupId,
      if (name != null) 'name': name,
      if (minOptions != null) 'min_options': minOptions,
      if (maxOptions != null) 'max_options': maxOptions,
      if (version != null) 'version': version,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalModifierGroupsCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? productId,
    Value<String>? groupId,
    Value<String>? name,
    Value<int>? minOptions,
    Value<int>? maxOptions,
    Value<int>? version,
    Value<int>? rowid,
  }) {
    return LocalModifierGroupsCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      productId: productId ?? this.productId,
      groupId: groupId ?? this.groupId,
      name: name ?? this.name,
      minOptions: minOptions ?? this.minOptions,
      maxOptions: maxOptions ?? this.maxOptions,
      version: version ?? this.version,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (productId.present) {
      map['product_id'] = Variable<String>(productId.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (minOptions.present) {
      map['min_options'] = Variable<int>(minOptions.value);
    }
    if (maxOptions.present) {
      map['max_options'] = Variable<int>(maxOptions.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalModifierGroupsCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('groupId: $groupId, ')
          ..write('name: $name, ')
          ..write('minOptions: $minOptions, ')
          ..write('maxOptions: $maxOptions, ')
          ..write('version: $version, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class LocalModifierOptions extends Table
    with TableInfo<LocalModifierOptions, LocalModifierOption> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LocalModifierOptions(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _productIdMeta = const VerificationMeta(
    'productId',
  );
  late final GeneratedColumn<String> productId = GeneratedColumn<String>(
    'product_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'group_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _optionIdMeta = const VerificationMeta(
    'optionId',
  );
  late final GeneratedColumn<String> optionId = GeneratedColumn<String>(
    'option_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(option_id) > 0)',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(name)) > 0)',
  );
  static const VerificationMeta _addPriceLakMeta = const VerificationMeta(
    'addPriceLak',
  );
  late final GeneratedColumn<int> addPriceLak = GeneratedColumn<int>(
    'add_price_lak',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (add_price_lak BETWEEN 0 AND 9007199254740991)',
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (version > 0)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
    optionId,
    name,
    addPriceLak,
    version,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_modifier_options';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalModifierOption> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('product_id')) {
      context.handle(
        _productIdMeta,
        productId.isAcceptableOrUnknown(data['product_id']!, _productIdMeta),
      );
    } else if (isInserting) {
      context.missing(_productIdMeta);
    }
    if (data.containsKey('group_id')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['group_id']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('option_id')) {
      context.handle(
        _optionIdMeta,
        optionId.isAcceptableOrUnknown(data['option_id']!, _optionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_optionIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('add_price_lak')) {
      context.handle(
        _addPriceLakMeta,
        addPriceLak.isAcceptableOrUnknown(
          data['add_price_lak']!,
          _addPriceLakMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_addPriceLakMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
    optionId,
  };
  @override
  LocalModifierOption map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalModifierOption(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      productId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_id'],
      )!,
      groupId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}group_id'],
      )!,
      optionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}option_id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      addPriceLak: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}add_price_lak'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
    );
  }

  @override
  LocalModifierOptions createAlias(String alias) {
    return LocalModifierOptions(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'PRIMARY KEY (tenant_id, store_id, user_id, product_id, group_id, option_id)',
    'FOREIGN KEY (tenant_id, store_id, user_id, product_id, group_id) REFERENCES local_modifier_groups(tenant_id, store_id, user_id, product_id, group_id) ON DELETE CASCADE',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class LocalModifierOption extends DataClass
    implements Insertable<LocalModifierOption> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String productId;
  final String groupId;
  final String optionId;
  final String name;
  final int addPriceLak;
  final int version;
  const LocalModifierOption({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.productId,
    required this.groupId,
    required this.optionId,
    required this.name,
    required this.addPriceLak,
    required this.version,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['product_id'] = Variable<String>(productId);
    map['group_id'] = Variable<String>(groupId);
    map['option_id'] = Variable<String>(optionId);
    map['name'] = Variable<String>(name);
    map['add_price_lak'] = Variable<int>(addPriceLak);
    map['version'] = Variable<int>(version);
    return map;
  }

  LocalModifierOptionsCompanion toCompanion(bool nullToAbsent) {
    return LocalModifierOptionsCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      productId: Value(productId),
      groupId: Value(groupId),
      optionId: Value(optionId),
      name: Value(name),
      addPriceLak: Value(addPriceLak),
      version: Value(version),
    );
  }

  factory LocalModifierOption.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalModifierOption(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      productId: serializer.fromJson<String>(json['product_id']),
      groupId: serializer.fromJson<String>(json['group_id']),
      optionId: serializer.fromJson<String>(json['option_id']),
      name: serializer.fromJson<String>(json['name']),
      addPriceLak: serializer.fromJson<int>(json['add_price_lak']),
      version: serializer.fromJson<int>(json['version']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'product_id': serializer.toJson<String>(productId),
      'group_id': serializer.toJson<String>(groupId),
      'option_id': serializer.toJson<String>(optionId),
      'name': serializer.toJson<String>(name),
      'add_price_lak': serializer.toJson<int>(addPriceLak),
      'version': serializer.toJson<int>(version),
    };
  }

  LocalModifierOption copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? productId,
    String? groupId,
    String? optionId,
    String? name,
    int? addPriceLak,
    int? version,
  }) => LocalModifierOption(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    productId: productId ?? this.productId,
    groupId: groupId ?? this.groupId,
    optionId: optionId ?? this.optionId,
    name: name ?? this.name,
    addPriceLak: addPriceLak ?? this.addPriceLak,
    version: version ?? this.version,
  );
  LocalModifierOption copyWithCompanion(LocalModifierOptionsCompanion data) {
    return LocalModifierOption(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      productId: data.productId.present ? data.productId.value : this.productId,
      groupId: data.groupId.present ? data.groupId.value : this.groupId,
      optionId: data.optionId.present ? data.optionId.value : this.optionId,
      name: data.name.present ? data.name.value : this.name,
      addPriceLak: data.addPriceLak.present
          ? data.addPriceLak.value
          : this.addPriceLak,
      version: data.version.present ? data.version.value : this.version,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalModifierOption(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('groupId: $groupId, ')
          ..write('optionId: $optionId, ')
          ..write('name: $name, ')
          ..write('addPriceLak: $addPriceLak, ')
          ..write('version: $version')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    tenantId,
    storeId,
    userId,
    productId,
    groupId,
    optionId,
    name,
    addPriceLak,
    version,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalModifierOption &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.productId == this.productId &&
          other.groupId == this.groupId &&
          other.optionId == this.optionId &&
          other.name == this.name &&
          other.addPriceLak == this.addPriceLak &&
          other.version == this.version);
}

class LocalModifierOptionsCompanion
    extends UpdateCompanion<LocalModifierOption> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> productId;
  final Value<String> groupId;
  final Value<String> optionId;
  final Value<String> name;
  final Value<int> addPriceLak;
  final Value<int> version;
  final Value<int> rowid;
  const LocalModifierOptionsCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.productId = const Value.absent(),
    this.groupId = const Value.absent(),
    this.optionId = const Value.absent(),
    this.name = const Value.absent(),
    this.addPriceLak = const Value.absent(),
    this.version = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalModifierOptionsCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String productId,
    required String groupId,
    required String optionId,
    required String name,
    required int addPriceLak,
    required int version,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       productId = Value(productId),
       groupId = Value(groupId),
       optionId = Value(optionId),
       name = Value(name),
       addPriceLak = Value(addPriceLak),
       version = Value(version);
  static Insertable<LocalModifierOption> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? productId,
    Expression<String>? groupId,
    Expression<String>? optionId,
    Expression<String>? name,
    Expression<int>? addPriceLak,
    Expression<int>? version,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (productId != null) 'product_id': productId,
      if (groupId != null) 'group_id': groupId,
      if (optionId != null) 'option_id': optionId,
      if (name != null) 'name': name,
      if (addPriceLak != null) 'add_price_lak': addPriceLak,
      if (version != null) 'version': version,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalModifierOptionsCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? productId,
    Value<String>? groupId,
    Value<String>? optionId,
    Value<String>? name,
    Value<int>? addPriceLak,
    Value<int>? version,
    Value<int>? rowid,
  }) {
    return LocalModifierOptionsCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      productId: productId ?? this.productId,
      groupId: groupId ?? this.groupId,
      optionId: optionId ?? this.optionId,
      name: name ?? this.name,
      addPriceLak: addPriceLak ?? this.addPriceLak,
      version: version ?? this.version,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (productId.present) {
      map['product_id'] = Variable<String>(productId.value);
    }
    if (groupId.present) {
      map['group_id'] = Variable<String>(groupId.value);
    }
    if (optionId.present) {
      map['option_id'] = Variable<String>(optionId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (addPriceLak.present) {
      map['add_price_lak'] = Variable<int>(addPriceLak.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalModifierOptionsCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('productId: $productId, ')
          ..write('groupId: $groupId, ')
          ..write('optionId: $optionId, ')
          ..write('name: $name, ')
          ..write('addPriceLak: $addPriceLak, ')
          ..write('version: $version, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class LocalDrafts extends Table with TableInfo<LocalDrafts, LocalDraft> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  LocalDrafts(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(tenant_id) > 0)',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(store_id) > 0)',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(user_id) > 0)',
  );
  static const VerificationMeta _draftIdMeta = const VerificationMeta(
    'draftId',
  );
  late final GeneratedColumn<String> draftId = GeneratedColumn<String>(
    'draft_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(draft_id) > 0)',
  );
  static const VerificationMeta _targetTicketIdMeta = const VerificationMeta(
    'targetTicketId',
  );
  late final GeneratedColumn<String> targetTicketId = GeneratedColumn<String>(
    'target_ticket_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: 'CHECK (target_ticket_id IS NULL OR length(trim(target_ticket_id)) > 0)',
  );
  static const VerificationMeta _newTicketNameMeta = const VerificationMeta(
    'newTicketName',
  );
  late final GeneratedColumn<String> newTicketName = GeneratedColumn<String>(
    'new_ticket_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'CHECK (new_ticket_name IS NULL OR length(trim(new_ticket_name)) > 0)',
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (state IN (\'DRAFT\', \'QUARANTINED\'))',
  );
  static const VerificationMeta _createdAtMsMeta = const VerificationMeta(
    'createdAtMs',
  );
  late final GeneratedColumn<int> createdAtMs = GeneratedColumn<int>(
    'created_at_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (created_at_ms >= 0)',
  );
  static const VerificationMeta _updatedAtMsMeta = const VerificationMeta(
    'updatedAtMs',
  );
  late final GeneratedColumn<int> updatedAtMs = GeneratedColumn<int>(
    'updated_at_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (updated_at_ms >= created_at_ms)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    draftId,
    targetTicketId,
    newTicketName,
    state,
    createdAtMs,
    updatedAtMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'local_drafts';
  @override
  VerificationContext validateIntegrity(
    Insertable<LocalDraft> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('draft_id')) {
      context.handle(
        _draftIdMeta,
        draftId.isAcceptableOrUnknown(data['draft_id']!, _draftIdMeta),
      );
    } else if (isInserting) {
      context.missing(_draftIdMeta);
    }
    if (data.containsKey('target_ticket_id')) {
      context.handle(
        _targetTicketIdMeta,
        targetTicketId.isAcceptableOrUnknown(
          data['target_ticket_id']!,
          _targetTicketIdMeta,
        ),
      );
    }
    if (data.containsKey('new_ticket_name')) {
      context.handle(
        _newTicketNameMeta,
        newTicketName.isAcceptableOrUnknown(
          data['new_ticket_name']!,
          _newTicketNameMeta,
        ),
      );
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('created_at_ms')) {
      context.handle(
        _createdAtMsMeta,
        createdAtMs.isAcceptableOrUnknown(
          data['created_at_ms']!,
          _createdAtMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_createdAtMsMeta);
    }
    if (data.containsKey('updated_at_ms')) {
      context.handle(
        _updatedAtMsMeta,
        updatedAtMs.isAcceptableOrUnknown(
          data['updated_at_ms']!,
          _updatedAtMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {tenantId, storeId, userId, draftId};
  @override
  LocalDraft map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LocalDraft(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      draftId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}draft_id'],
      )!,
      targetTicketId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_ticket_id'],
      ),
      newTicketName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}new_ticket_name'],
      ),
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      createdAtMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at_ms'],
      )!,
      updatedAtMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_ms'],
      )!,
    );
  }

  @override
  LocalDrafts createAlias(String alias) {
    return LocalDrafts(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'CHECK (target_ticket_id IS NULL OR new_ticket_name IS NULL)',
    'PRIMARY KEY (tenant_id, store_id, user_id, draft_id)',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class LocalDraft extends DataClass implements Insertable<LocalDraft> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String draftId;
  final String? targetTicketId;
  final String? newTicketName;
  final String state;
  final int createdAtMs;
  final int updatedAtMs;
  const LocalDraft({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.draftId,
    this.targetTicketId,
    this.newTicketName,
    required this.state,
    required this.createdAtMs,
    required this.updatedAtMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['draft_id'] = Variable<String>(draftId);
    if (!nullToAbsent || targetTicketId != null) {
      map['target_ticket_id'] = Variable<String>(targetTicketId);
    }
    if (!nullToAbsent || newTicketName != null) {
      map['new_ticket_name'] = Variable<String>(newTicketName);
    }
    map['state'] = Variable<String>(state);
    map['created_at_ms'] = Variable<int>(createdAtMs);
    map['updated_at_ms'] = Variable<int>(updatedAtMs);
    return map;
  }

  LocalDraftsCompanion toCompanion(bool nullToAbsent) {
    return LocalDraftsCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      draftId: Value(draftId),
      targetTicketId: targetTicketId == null && nullToAbsent
          ? const Value.absent()
          : Value(targetTicketId),
      newTicketName: newTicketName == null && nullToAbsent
          ? const Value.absent()
          : Value(newTicketName),
      state: Value(state),
      createdAtMs: Value(createdAtMs),
      updatedAtMs: Value(updatedAtMs),
    );
  }

  factory LocalDraft.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LocalDraft(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      draftId: serializer.fromJson<String>(json['draft_id']),
      targetTicketId: serializer.fromJson<String?>(json['target_ticket_id']),
      newTicketName: serializer.fromJson<String?>(json['new_ticket_name']),
      state: serializer.fromJson<String>(json['state']),
      createdAtMs: serializer.fromJson<int>(json['created_at_ms']),
      updatedAtMs: serializer.fromJson<int>(json['updated_at_ms']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'draft_id': serializer.toJson<String>(draftId),
      'target_ticket_id': serializer.toJson<String?>(targetTicketId),
      'new_ticket_name': serializer.toJson<String?>(newTicketName),
      'state': serializer.toJson<String>(state),
      'created_at_ms': serializer.toJson<int>(createdAtMs),
      'updated_at_ms': serializer.toJson<int>(updatedAtMs),
    };
  }

  LocalDraft copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? draftId,
    Value<String?> targetTicketId = const Value.absent(),
    Value<String?> newTicketName = const Value.absent(),
    String? state,
    int? createdAtMs,
    int? updatedAtMs,
  }) => LocalDraft(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    draftId: draftId ?? this.draftId,
    targetTicketId: targetTicketId.present
        ? targetTicketId.value
        : this.targetTicketId,
    newTicketName: newTicketName.present
        ? newTicketName.value
        : this.newTicketName,
    state: state ?? this.state,
    createdAtMs: createdAtMs ?? this.createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );
  LocalDraft copyWithCompanion(LocalDraftsCompanion data) {
    return LocalDraft(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      draftId: data.draftId.present ? data.draftId.value : this.draftId,
      targetTicketId: data.targetTicketId.present
          ? data.targetTicketId.value
          : this.targetTicketId,
      newTicketName: data.newTicketName.present
          ? data.newTicketName.value
          : this.newTicketName,
      state: data.state.present ? data.state.value : this.state,
      createdAtMs: data.createdAtMs.present
          ? data.createdAtMs.value
          : this.createdAtMs,
      updatedAtMs: data.updatedAtMs.present
          ? data.updatedAtMs.value
          : this.updatedAtMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LocalDraft(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('draftId: $draftId, ')
          ..write('targetTicketId: $targetTicketId, ')
          ..write('newTicketName: $newTicketName, ')
          ..write('state: $state, ')
          ..write('createdAtMs: $createdAtMs, ')
          ..write('updatedAtMs: $updatedAtMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    tenantId,
    storeId,
    userId,
    draftId,
    targetTicketId,
    newTicketName,
    state,
    createdAtMs,
    updatedAtMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LocalDraft &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.draftId == this.draftId &&
          other.targetTicketId == this.targetTicketId &&
          other.newTicketName == this.newTicketName &&
          other.state == this.state &&
          other.createdAtMs == this.createdAtMs &&
          other.updatedAtMs == this.updatedAtMs);
}

class LocalDraftsCompanion extends UpdateCompanion<LocalDraft> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> draftId;
  final Value<String?> targetTicketId;
  final Value<String?> newTicketName;
  final Value<String> state;
  final Value<int> createdAtMs;
  final Value<int> updatedAtMs;
  final Value<int> rowid;
  const LocalDraftsCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.draftId = const Value.absent(),
    this.targetTicketId = const Value.absent(),
    this.newTicketName = const Value.absent(),
    this.state = const Value.absent(),
    this.createdAtMs = const Value.absent(),
    this.updatedAtMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LocalDraftsCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String draftId,
    this.targetTicketId = const Value.absent(),
    this.newTicketName = const Value.absent(),
    required String state,
    required int createdAtMs,
    required int updatedAtMs,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       draftId = Value(draftId),
       state = Value(state),
       createdAtMs = Value(createdAtMs),
       updatedAtMs = Value(updatedAtMs);
  static Insertable<LocalDraft> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? draftId,
    Expression<String>? targetTicketId,
    Expression<String>? newTicketName,
    Expression<String>? state,
    Expression<int>? createdAtMs,
    Expression<int>? updatedAtMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (draftId != null) 'draft_id': draftId,
      if (targetTicketId != null) 'target_ticket_id': targetTicketId,
      if (newTicketName != null) 'new_ticket_name': newTicketName,
      if (state != null) 'state': state,
      if (createdAtMs != null) 'created_at_ms': createdAtMs,
      if (updatedAtMs != null) 'updated_at_ms': updatedAtMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LocalDraftsCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? draftId,
    Value<String?>? targetTicketId,
    Value<String?>? newTicketName,
    Value<String>? state,
    Value<int>? createdAtMs,
    Value<int>? updatedAtMs,
    Value<int>? rowid,
  }) {
    return LocalDraftsCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      draftId: draftId ?? this.draftId,
      targetTicketId: targetTicketId ?? this.targetTicketId,
      newTicketName: newTicketName ?? this.newTicketName,
      state: state ?? this.state,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (draftId.present) {
      map['draft_id'] = Variable<String>(draftId.value);
    }
    if (targetTicketId.present) {
      map['target_ticket_id'] = Variable<String>(targetTicketId.value);
    }
    if (newTicketName.present) {
      map['new_ticket_name'] = Variable<String>(newTicketName.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (createdAtMs.present) {
      map['created_at_ms'] = Variable<int>(createdAtMs.value);
    }
    if (updatedAtMs.present) {
      map['updated_at_ms'] = Variable<int>(updatedAtMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LocalDraftsCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('draftId: $draftId, ')
          ..write('targetTicketId: $targetTicketId, ')
          ..write('newTicketName: $newTicketName, ')
          ..write('state: $state, ')
          ..write('createdAtMs: $createdAtMs, ')
          ..write('updatedAtMs: $updatedAtMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class DraftLines extends Table with TableInfo<DraftLines, DraftLine> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  DraftLines(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tenantIdMeta = const VerificationMeta(
    'tenantId',
  );
  late final GeneratedColumn<String> tenantId = GeneratedColumn<String>(
    'tenant_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _storeIdMeta = const VerificationMeta(
    'storeId',
  );
  late final GeneratedColumn<String> storeId = GeneratedColumn<String>(
    'store_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  late final GeneratedColumn<String> userId = GeneratedColumn<String>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _draftIdMeta = const VerificationMeta(
    'draftId',
  );
  late final GeneratedColumn<String> draftId = GeneratedColumn<String>(
    'draft_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _lineIdMeta = const VerificationMeta('lineId');
  late final GeneratedColumn<String> lineId = GeneratedColumn<String>(
    'line_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(line_id) > 0)',
  );
  static const VerificationMeta _productIdMeta = const VerificationMeta(
    'productId',
  );
  late final GeneratedColumn<String> productId = GeneratedColumn<String>(
    'product_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(product_id) > 0)',
  );
  static const VerificationMeta _productNameMeta = const VerificationMeta(
    'productName',
  );
  late final GeneratedColumn<String> productName = GeneratedColumn<String>(
    'product_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(product_name)) > 0)',
  );
  static const VerificationMeta _catalogVersionMeta = const VerificationMeta(
    'catalogVersion',
  );
  late final GeneratedColumn<int> catalogVersion = GeneratedColumn<int>(
    'catalog_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (catalog_version > 0)',
  );
  static const VerificationMeta _stationIdMeta = const VerificationMeta(
    'stationId',
  );
  late final GeneratedColumn<String> stationId = GeneratedColumn<String>(
    'station_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(station_id) > 0)',
  );
  static const VerificationMeta _unitBaseLakMeta = const VerificationMeta(
    'unitBaseLak',
  );
  late final GeneratedColumn<int> unitBaseLak = GeneratedColumn<int>(
    'unit_base_lak',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (unit_base_lak BETWEEN 0 AND 9007199254740991)',
  );
  static const VerificationMeta _unitModifierLakMeta = const VerificationMeta(
    'unitModifierLak',
  );
  late final GeneratedColumn<int> unitModifierLak = GeneratedColumn<int>(
    'unit_modifier_lak',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (unit_modifier_lak BETWEEN 0 AND 9007199254740991)',
  );
  static const VerificationMeta _modifierSnapshotJsonMeta =
      const VerificationMeta('modifierSnapshotJson');
  late final GeneratedColumn<String> modifierSnapshotJson =
      GeneratedColumn<String>(
        'modifier_snapshot_json',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
        $customConstraints: 'NOT NULL CHECK (json_valid(modifier_snapshot_json) AND json_type(modifier_snapshot_json) = \'array\')',
      );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _quantityMeta = const VerificationMeta(
    'quantity',
  );
  late final GeneratedColumn<int> quantity = GeneratedColumn<int>(
    'quantity',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (quantity BETWEEN 1 AND 99)',
  );
  @override
  List<GeneratedColumn> get $columns => [
    tenantId,
    storeId,
    userId,
    draftId,
    lineId,
    productId,
    productName,
    catalogVersion,
    stationId,
    unitBaseLak,
    unitModifierLak,
    modifierSnapshotJson,
    note,
    quantity,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'draft_lines';
  @override
  VerificationContext validateIntegrity(
    Insertable<DraftLine> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tenant_id')) {
      context.handle(
        _tenantIdMeta,
        tenantId.isAcceptableOrUnknown(data['tenant_id']!, _tenantIdMeta),
      );
    } else if (isInserting) {
      context.missing(_tenantIdMeta);
    }
    if (data.containsKey('store_id')) {
      context.handle(
        _storeIdMeta,
        storeId.isAcceptableOrUnknown(data['store_id']!, _storeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_storeIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('draft_id')) {
      context.handle(
        _draftIdMeta,
        draftId.isAcceptableOrUnknown(data['draft_id']!, _draftIdMeta),
      );
    } else if (isInserting) {
      context.missing(_draftIdMeta);
    }
    if (data.containsKey('line_id')) {
      context.handle(
        _lineIdMeta,
        lineId.isAcceptableOrUnknown(data['line_id']!, _lineIdMeta),
      );
    } else if (isInserting) {
      context.missing(_lineIdMeta);
    }
    if (data.containsKey('product_id')) {
      context.handle(
        _productIdMeta,
        productId.isAcceptableOrUnknown(data['product_id']!, _productIdMeta),
      );
    } else if (isInserting) {
      context.missing(_productIdMeta);
    }
    if (data.containsKey('product_name')) {
      context.handle(
        _productNameMeta,
        productName.isAcceptableOrUnknown(
          data['product_name']!,
          _productNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_productNameMeta);
    }
    if (data.containsKey('catalog_version')) {
      context.handle(
        _catalogVersionMeta,
        catalogVersion.isAcceptableOrUnknown(
          data['catalog_version']!,
          _catalogVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_catalogVersionMeta);
    }
    if (data.containsKey('station_id')) {
      context.handle(
        _stationIdMeta,
        stationId.isAcceptableOrUnknown(data['station_id']!, _stationIdMeta),
      );
    } else if (isInserting) {
      context.missing(_stationIdMeta);
    }
    if (data.containsKey('unit_base_lak')) {
      context.handle(
        _unitBaseLakMeta,
        unitBaseLak.isAcceptableOrUnknown(
          data['unit_base_lak']!,
          _unitBaseLakMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_unitBaseLakMeta);
    }
    if (data.containsKey('unit_modifier_lak')) {
      context.handle(
        _unitModifierLakMeta,
        unitModifierLak.isAcceptableOrUnknown(
          data['unit_modifier_lak']!,
          _unitModifierLakMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_unitModifierLakMeta);
    }
    if (data.containsKey('modifier_snapshot_json')) {
      context.handle(
        _modifierSnapshotJsonMeta,
        modifierSnapshotJson.isAcceptableOrUnknown(
          data['modifier_snapshot_json']!,
          _modifierSnapshotJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_modifierSnapshotJsonMeta);
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    } else if (isInserting) {
      context.missing(_noteMeta);
    }
    if (data.containsKey('quantity')) {
      context.handle(
        _quantityMeta,
        quantity.isAcceptableOrUnknown(data['quantity']!, _quantityMeta),
      );
    } else if (isInserting) {
      context.missing(_quantityMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {
    tenantId,
    storeId,
    userId,
    draftId,
    lineId,
  };
  @override
  DraftLine map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DraftLine(
      tenantId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tenant_id'],
      )!,
      storeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}store_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_id'],
      )!,
      draftId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}draft_id'],
      )!,
      lineId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}line_id'],
      )!,
      productId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_id'],
      )!,
      productName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}product_name'],
      )!,
      catalogVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}catalog_version'],
      )!,
      stationId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}station_id'],
      )!,
      unitBaseLak: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unit_base_lak'],
      )!,
      unitModifierLak: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}unit_modifier_lak'],
      )!,
      modifierSnapshotJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}modifier_snapshot_json'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      )!,
      quantity: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}quantity'],
      )!,
    );
  }

  @override
  DraftLines createAlias(String alias) {
    return DraftLines(attachedDatabase, alias);
  }

  @override
  bool get isStrict => true;
  @override
  List<String> get customConstraints => const [
    'CHECK (unit_base_lak <= 9007199254740991 / quantity - unit_modifier_lak)',
    'PRIMARY KEY (tenant_id, store_id, user_id, draft_id, line_id)',
    'FOREIGN KEY (tenant_id, store_id, user_id, draft_id) REFERENCES local_drafts(tenant_id, store_id, user_id, draft_id) ON DELETE RESTRICT',
  ];
  @override
  bool get dontWriteConstraints => true;
}

class DraftLine extends DataClass implements Insertable<DraftLine> {
  final String tenantId;
  final String storeId;
  final String userId;
  final String draftId;
  final String lineId;
  final String productId;
  final String productName;
  final int catalogVersion;
  final String stationId;
  final int unitBaseLak;
  final int unitModifierLak;
  final String modifierSnapshotJson;
  final String note;
  final int quantity;
  const DraftLine({
    required this.tenantId,
    required this.storeId,
    required this.userId,
    required this.draftId,
    required this.lineId,
    required this.productId,
    required this.productName,
    required this.catalogVersion,
    required this.stationId,
    required this.unitBaseLak,
    required this.unitModifierLak,
    required this.modifierSnapshotJson,
    required this.note,
    required this.quantity,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['tenant_id'] = Variable<String>(tenantId);
    map['store_id'] = Variable<String>(storeId);
    map['user_id'] = Variable<String>(userId);
    map['draft_id'] = Variable<String>(draftId);
    map['line_id'] = Variable<String>(lineId);
    map['product_id'] = Variable<String>(productId);
    map['product_name'] = Variable<String>(productName);
    map['catalog_version'] = Variable<int>(catalogVersion);
    map['station_id'] = Variable<String>(stationId);
    map['unit_base_lak'] = Variable<int>(unitBaseLak);
    map['unit_modifier_lak'] = Variable<int>(unitModifierLak);
    map['modifier_snapshot_json'] = Variable<String>(modifierSnapshotJson);
    map['note'] = Variable<String>(note);
    map['quantity'] = Variable<int>(quantity);
    return map;
  }

  DraftLinesCompanion toCompanion(bool nullToAbsent) {
    return DraftLinesCompanion(
      tenantId: Value(tenantId),
      storeId: Value(storeId),
      userId: Value(userId),
      draftId: Value(draftId),
      lineId: Value(lineId),
      productId: Value(productId),
      productName: Value(productName),
      catalogVersion: Value(catalogVersion),
      stationId: Value(stationId),
      unitBaseLak: Value(unitBaseLak),
      unitModifierLak: Value(unitModifierLak),
      modifierSnapshotJson: Value(modifierSnapshotJson),
      note: Value(note),
      quantity: Value(quantity),
    );
  }

  factory DraftLine.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DraftLine(
      tenantId: serializer.fromJson<String>(json['tenant_id']),
      storeId: serializer.fromJson<String>(json['store_id']),
      userId: serializer.fromJson<String>(json['user_id']),
      draftId: serializer.fromJson<String>(json['draft_id']),
      lineId: serializer.fromJson<String>(json['line_id']),
      productId: serializer.fromJson<String>(json['product_id']),
      productName: serializer.fromJson<String>(json['product_name']),
      catalogVersion: serializer.fromJson<int>(json['catalog_version']),
      stationId: serializer.fromJson<String>(json['station_id']),
      unitBaseLak: serializer.fromJson<int>(json['unit_base_lak']),
      unitModifierLak: serializer.fromJson<int>(json['unit_modifier_lak']),
      modifierSnapshotJson: serializer.fromJson<String>(
        json['modifier_snapshot_json'],
      ),
      note: serializer.fromJson<String>(json['note']),
      quantity: serializer.fromJson<int>(json['quantity']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'tenant_id': serializer.toJson<String>(tenantId),
      'store_id': serializer.toJson<String>(storeId),
      'user_id': serializer.toJson<String>(userId),
      'draft_id': serializer.toJson<String>(draftId),
      'line_id': serializer.toJson<String>(lineId),
      'product_id': serializer.toJson<String>(productId),
      'product_name': serializer.toJson<String>(productName),
      'catalog_version': serializer.toJson<int>(catalogVersion),
      'station_id': serializer.toJson<String>(stationId),
      'unit_base_lak': serializer.toJson<int>(unitBaseLak),
      'unit_modifier_lak': serializer.toJson<int>(unitModifierLak),
      'modifier_snapshot_json': serializer.toJson<String>(modifierSnapshotJson),
      'note': serializer.toJson<String>(note),
      'quantity': serializer.toJson<int>(quantity),
    };
  }

  DraftLine copyWith({
    String? tenantId,
    String? storeId,
    String? userId,
    String? draftId,
    String? lineId,
    String? productId,
    String? productName,
    int? catalogVersion,
    String? stationId,
    int? unitBaseLak,
    int? unitModifierLak,
    String? modifierSnapshotJson,
    String? note,
    int? quantity,
  }) => DraftLine(
    tenantId: tenantId ?? this.tenantId,
    storeId: storeId ?? this.storeId,
    userId: userId ?? this.userId,
    draftId: draftId ?? this.draftId,
    lineId: lineId ?? this.lineId,
    productId: productId ?? this.productId,
    productName: productName ?? this.productName,
    catalogVersion: catalogVersion ?? this.catalogVersion,
    stationId: stationId ?? this.stationId,
    unitBaseLak: unitBaseLak ?? this.unitBaseLak,
    unitModifierLak: unitModifierLak ?? this.unitModifierLak,
    modifierSnapshotJson: modifierSnapshotJson ?? this.modifierSnapshotJson,
    note: note ?? this.note,
    quantity: quantity ?? this.quantity,
  );
  DraftLine copyWithCompanion(DraftLinesCompanion data) {
    return DraftLine(
      tenantId: data.tenantId.present ? data.tenantId.value : this.tenantId,
      storeId: data.storeId.present ? data.storeId.value : this.storeId,
      userId: data.userId.present ? data.userId.value : this.userId,
      draftId: data.draftId.present ? data.draftId.value : this.draftId,
      lineId: data.lineId.present ? data.lineId.value : this.lineId,
      productId: data.productId.present ? data.productId.value : this.productId,
      productName: data.productName.present
          ? data.productName.value
          : this.productName,
      catalogVersion: data.catalogVersion.present
          ? data.catalogVersion.value
          : this.catalogVersion,
      stationId: data.stationId.present ? data.stationId.value : this.stationId,
      unitBaseLak: data.unitBaseLak.present
          ? data.unitBaseLak.value
          : this.unitBaseLak,
      unitModifierLak: data.unitModifierLak.present
          ? data.unitModifierLak.value
          : this.unitModifierLak,
      modifierSnapshotJson: data.modifierSnapshotJson.present
          ? data.modifierSnapshotJson.value
          : this.modifierSnapshotJson,
      note: data.note.present ? data.note.value : this.note,
      quantity: data.quantity.present ? data.quantity.value : this.quantity,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DraftLine(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('draftId: $draftId, ')
          ..write('lineId: $lineId, ')
          ..write('productId: $productId, ')
          ..write('productName: $productName, ')
          ..write('catalogVersion: $catalogVersion, ')
          ..write('stationId: $stationId, ')
          ..write('unitBaseLak: $unitBaseLak, ')
          ..write('unitModifierLak: $unitModifierLak, ')
          ..write('modifierSnapshotJson: $modifierSnapshotJson, ')
          ..write('note: $note, ')
          ..write('quantity: $quantity')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    tenantId,
    storeId,
    userId,
    draftId,
    lineId,
    productId,
    productName,
    catalogVersion,
    stationId,
    unitBaseLak,
    unitModifierLak,
    modifierSnapshotJson,
    note,
    quantity,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DraftLine &&
          other.tenantId == this.tenantId &&
          other.storeId == this.storeId &&
          other.userId == this.userId &&
          other.draftId == this.draftId &&
          other.lineId == this.lineId &&
          other.productId == this.productId &&
          other.productName == this.productName &&
          other.catalogVersion == this.catalogVersion &&
          other.stationId == this.stationId &&
          other.unitBaseLak == this.unitBaseLak &&
          other.unitModifierLak == this.unitModifierLak &&
          other.modifierSnapshotJson == this.modifierSnapshotJson &&
          other.note == this.note &&
          other.quantity == this.quantity);
}

class DraftLinesCompanion extends UpdateCompanion<DraftLine> {
  final Value<String> tenantId;
  final Value<String> storeId;
  final Value<String> userId;
  final Value<String> draftId;
  final Value<String> lineId;
  final Value<String> productId;
  final Value<String> productName;
  final Value<int> catalogVersion;
  final Value<String> stationId;
  final Value<int> unitBaseLak;
  final Value<int> unitModifierLak;
  final Value<String> modifierSnapshotJson;
  final Value<String> note;
  final Value<int> quantity;
  final Value<int> rowid;
  const DraftLinesCompanion({
    this.tenantId = const Value.absent(),
    this.storeId = const Value.absent(),
    this.userId = const Value.absent(),
    this.draftId = const Value.absent(),
    this.lineId = const Value.absent(),
    this.productId = const Value.absent(),
    this.productName = const Value.absent(),
    this.catalogVersion = const Value.absent(),
    this.stationId = const Value.absent(),
    this.unitBaseLak = const Value.absent(),
    this.unitModifierLak = const Value.absent(),
    this.modifierSnapshotJson = const Value.absent(),
    this.note = const Value.absent(),
    this.quantity = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DraftLinesCompanion.insert({
    required String tenantId,
    required String storeId,
    required String userId,
    required String draftId,
    required String lineId,
    required String productId,
    required String productName,
    required int catalogVersion,
    required String stationId,
    required int unitBaseLak,
    required int unitModifierLak,
    required String modifierSnapshotJson,
    required String note,
    required int quantity,
    this.rowid = const Value.absent(),
  }) : tenantId = Value(tenantId),
       storeId = Value(storeId),
       userId = Value(userId),
       draftId = Value(draftId),
       lineId = Value(lineId),
       productId = Value(productId),
       productName = Value(productName),
       catalogVersion = Value(catalogVersion),
       stationId = Value(stationId),
       unitBaseLak = Value(unitBaseLak),
       unitModifierLak = Value(unitModifierLak),
       modifierSnapshotJson = Value(modifierSnapshotJson),
       note = Value(note),
       quantity = Value(quantity);
  static Insertable<DraftLine> custom({
    Expression<String>? tenantId,
    Expression<String>? storeId,
    Expression<String>? userId,
    Expression<String>? draftId,
    Expression<String>? lineId,
    Expression<String>? productId,
    Expression<String>? productName,
    Expression<int>? catalogVersion,
    Expression<String>? stationId,
    Expression<int>? unitBaseLak,
    Expression<int>? unitModifierLak,
    Expression<String>? modifierSnapshotJson,
    Expression<String>? note,
    Expression<int>? quantity,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tenantId != null) 'tenant_id': tenantId,
      if (storeId != null) 'store_id': storeId,
      if (userId != null) 'user_id': userId,
      if (draftId != null) 'draft_id': draftId,
      if (lineId != null) 'line_id': lineId,
      if (productId != null) 'product_id': productId,
      if (productName != null) 'product_name': productName,
      if (catalogVersion != null) 'catalog_version': catalogVersion,
      if (stationId != null) 'station_id': stationId,
      if (unitBaseLak != null) 'unit_base_lak': unitBaseLak,
      if (unitModifierLak != null) 'unit_modifier_lak': unitModifierLak,
      if (modifierSnapshotJson != null)
        'modifier_snapshot_json': modifierSnapshotJson,
      if (note != null) 'note': note,
      if (quantity != null) 'quantity': quantity,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DraftLinesCompanion copyWith({
    Value<String>? tenantId,
    Value<String>? storeId,
    Value<String>? userId,
    Value<String>? draftId,
    Value<String>? lineId,
    Value<String>? productId,
    Value<String>? productName,
    Value<int>? catalogVersion,
    Value<String>? stationId,
    Value<int>? unitBaseLak,
    Value<int>? unitModifierLak,
    Value<String>? modifierSnapshotJson,
    Value<String>? note,
    Value<int>? quantity,
    Value<int>? rowid,
  }) {
    return DraftLinesCompanion(
      tenantId: tenantId ?? this.tenantId,
      storeId: storeId ?? this.storeId,
      userId: userId ?? this.userId,
      draftId: draftId ?? this.draftId,
      lineId: lineId ?? this.lineId,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      catalogVersion: catalogVersion ?? this.catalogVersion,
      stationId: stationId ?? this.stationId,
      unitBaseLak: unitBaseLak ?? this.unitBaseLak,
      unitModifierLak: unitModifierLak ?? this.unitModifierLak,
      modifierSnapshotJson: modifierSnapshotJson ?? this.modifierSnapshotJson,
      note: note ?? this.note,
      quantity: quantity ?? this.quantity,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tenantId.present) {
      map['tenant_id'] = Variable<String>(tenantId.value);
    }
    if (storeId.present) {
      map['store_id'] = Variable<String>(storeId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<String>(userId.value);
    }
    if (draftId.present) {
      map['draft_id'] = Variable<String>(draftId.value);
    }
    if (lineId.present) {
      map['line_id'] = Variable<String>(lineId.value);
    }
    if (productId.present) {
      map['product_id'] = Variable<String>(productId.value);
    }
    if (productName.present) {
      map['product_name'] = Variable<String>(productName.value);
    }
    if (catalogVersion.present) {
      map['catalog_version'] = Variable<int>(catalogVersion.value);
    }
    if (stationId.present) {
      map['station_id'] = Variable<String>(stationId.value);
    }
    if (unitBaseLak.present) {
      map['unit_base_lak'] = Variable<int>(unitBaseLak.value);
    }
    if (unitModifierLak.present) {
      map['unit_modifier_lak'] = Variable<int>(unitModifierLak.value);
    }
    if (modifierSnapshotJson.present) {
      map['modifier_snapshot_json'] = Variable<String>(
        modifierSnapshotJson.value,
      );
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (quantity.present) {
      map['quantity'] = Variable<int>(quantity.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DraftLinesCompanion(')
          ..write('tenantId: $tenantId, ')
          ..write('storeId: $storeId, ')
          ..write('userId: $userId, ')
          ..write('draftId: $draftId, ')
          ..write('lineId: $lineId, ')
          ..write('productId: $productId, ')
          ..write('productName: $productName, ')
          ..write('catalogVersion: $catalogVersion, ')
          ..write('stationId: $stationId, ')
          ..write('unitBaseLak: $unitBaseLak, ')
          ..write('unitModifierLak: $unitModifierLak, ')
          ..write('modifierSnapshotJson: $modifierSnapshotJson, ')
          ..write('note: $note, ')
          ..write('quantity: $quantity, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$LocalDatabase extends GeneratedDatabase {
  _$LocalDatabase(QueryExecutor e) : super(e);
  $LocalDatabaseManager get managers => $LocalDatabaseManager(this);
  late final LocalCategories localCategories = LocalCategories(this);
  late final LocalProducts localProducts = LocalProducts(this);
  late final Index localProductsCategoryOrder = Index(
    'local_products_category_order',
    'CREATE INDEX local_products_category_order ON local_products (tenant_id, store_id, user_id, archived, category_id, name_lo, product_id)',
  );
  late final Index localProductsNameOrder = Index(
    'local_products_name_order',
    'CREATE INDEX local_products_name_order ON local_products (tenant_id, store_id, user_id, archived, name_lo, product_id)',
  );
  late final LocalModifierGroups localModifierGroups = LocalModifierGroups(
    this,
  );
  late final LocalModifierOptions localModifierOptions = LocalModifierOptions(
    this,
  );
  late final LocalDrafts localDrafts = LocalDrafts(this);
  late final Index localDraftsScopeState = Index(
    'local_drafts_scope_state',
    'CREATE INDEX local_drafts_scope_state ON local_drafts (tenant_id, store_id, user_id, state, updated_at_ms, draft_id)',
  );
  late final DraftLines draftLines = DraftLines(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    localCategories,
    localProducts,
    localProductsCategoryOrder,
    localProductsNameOrder,
    localModifierGroups,
    localModifierOptions,
    localDrafts,
    localDraftsScopeState,
    draftLines,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'local_products',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('local_modifier_groups', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'local_modifier_groups',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('local_modifier_options', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $LocalCategoriesCreateCompanionBuilder =
    LocalCategoriesCompanion Function({
      required String tenantId,
      required String storeId,
      required String userId,
      required String categoryId,
      required String name,
      required int version,
      Value<int> rowid,
    });
typedef $LocalCategoriesUpdateCompanionBuilder =
    LocalCategoriesCompanion Function({
      Value<String> tenantId,
      Value<String> storeId,
      Value<String> userId,
      Value<String> categoryId,
      Value<String> name,
      Value<int> version,
      Value<int> rowid,
    });

class $LocalCategoriesFilterComposer
    extends Composer<_$LocalDatabase, LocalCategories> {
  $LocalCategoriesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );
}

class $LocalCategoriesOrderingComposer
    extends Composer<_$LocalDatabase, LocalCategories> {
  $LocalCategoriesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );
}

class $LocalCategoriesAnnotationComposer
    extends Composer<_$LocalDatabase, LocalCategories> {
  $LocalCategoriesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);
}

class $LocalCategoriesTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          LocalCategories,
          LocalCategory,
          $LocalCategoriesFilterComposer,
          $LocalCategoriesOrderingComposer,
          $LocalCategoriesAnnotationComposer,
          $LocalCategoriesCreateCompanionBuilder,
          $LocalCategoriesUpdateCompanionBuilder,
          (
            LocalCategory,
            BaseReferences<_$LocalDatabase, LocalCategories, LocalCategory>,
          ),
          LocalCategory,
          PrefetchHooks Function()
        > {
  $LocalCategoriesTableManager(_$LocalDatabase db, LocalCategories table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LocalCategoriesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LocalCategoriesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LocalCategoriesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> categoryId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalCategoriesCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                categoryId: categoryId,
                name: name,
                version: version,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String categoryId,
                required String name,
                required int version,
                Value<int> rowid = const Value.absent(),
              }) => LocalCategoriesCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                categoryId: categoryId,
                name: name,
                version: version,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LocalCategories, LocalCategory>(table),
                  BaseReferences<
                    _$LocalDatabase,
                    LocalCategories,
                    LocalCategory
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $LocalCategoriesProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      LocalCategories,
      LocalCategory,
      $LocalCategoriesFilterComposer,
      $LocalCategoriesOrderingComposer,
      $LocalCategoriesAnnotationComposer,
      $LocalCategoriesCreateCompanionBuilder,
      $LocalCategoriesUpdateCompanionBuilder,
      (
        LocalCategory,
        BaseReferences<_$LocalDatabase, LocalCategories, LocalCategory>,
      ),
      LocalCategory,
      PrefetchHooks Function()
    >;
typedef $LocalProductsCreateCompanionBuilder = LocalProductsCompanion Function({
  required String tenantId,
  required String storeId,
  required String userId,
  required String productId,
  required String categoryId,
  required String sku,
  required String skuKey,
  required String nameLo,
  required String nameEn,
  required String nameTh,
  required String searchKey,
  required int priceLak,
  required int version,
  required String stationId,
  Value<String?> thumbnailKey,
  required int available,
  required int archived,
  Value<int> rowid,
});
typedef $LocalProductsUpdateCompanionBuilder = LocalProductsCompanion Function({
  Value<String> tenantId,
  Value<String> storeId,
  Value<String> userId,
  Value<String> productId,
  Value<String> categoryId,
  Value<String> sku,
  Value<String> skuKey,
  Value<String> nameLo,
  Value<String> nameEn,
  Value<String> nameTh,
  Value<String> searchKey,
  Value<int> priceLak,
  Value<int> version,
  Value<String> stationId,
  Value<String?> thumbnailKey,
  Value<int> available,
  Value<int> archived,
  Value<int> rowid,
});

class $LocalProductsFilterComposer
    extends Composer<_$LocalDatabase, LocalProducts> {
  $LocalProductsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sku => $composableBuilder(
    column: $table.sku,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get skuKey => $composableBuilder(
    column: $table.skuKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nameLo => $composableBuilder(
    column: $table.nameLo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nameEn => $composableBuilder(
    column: $table.nameEn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get nameTh => $composableBuilder(
    column: $table.nameTh,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get searchKey => $composableBuilder(
    column: $table.searchKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get priceLak => $composableBuilder(
    column: $table.priceLak,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get thumbnailKey => $composableBuilder(
    column: $table.thumbnailKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get available => $composableBuilder(
    column: $table.available,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnFilters(column),
  );
}

class $LocalProductsOrderingComposer
    extends Composer<_$LocalDatabase, LocalProducts> {
  $LocalProductsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sku => $composableBuilder(
    column: $table.sku,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get skuKey => $composableBuilder(
    column: $table.skuKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nameLo => $composableBuilder(
    column: $table.nameLo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nameEn => $composableBuilder(
    column: $table.nameEn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get nameTh => $composableBuilder(
    column: $table.nameTh,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get searchKey => $composableBuilder(
    column: $table.searchKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get priceLak => $composableBuilder(
    column: $table.priceLak,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get thumbnailKey => $composableBuilder(
    column: $table.thumbnailKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get available => $composableBuilder(
    column: $table.available,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get archived => $composableBuilder(
    column: $table.archived,
    builder: (column) => ColumnOrderings(column),
  );
}

class $LocalProductsAnnotationComposer
    extends Composer<_$LocalDatabase, LocalProducts> {
  $LocalProductsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get productId =>
      $composableBuilder(column: $table.productId, builder: (column) => column);

  GeneratedColumn<String> get categoryId => $composableBuilder(
    column: $table.categoryId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sku =>
      $composableBuilder(column: $table.sku, builder: (column) => column);

  GeneratedColumn<String> get skuKey =>
      $composableBuilder(column: $table.skuKey, builder: (column) => column);

  GeneratedColumn<String> get nameLo =>
      $composableBuilder(column: $table.nameLo, builder: (column) => column);

  GeneratedColumn<String> get nameEn =>
      $composableBuilder(column: $table.nameEn, builder: (column) => column);

  GeneratedColumn<String> get nameTh =>
      $composableBuilder(column: $table.nameTh, builder: (column) => column);

  GeneratedColumn<String> get searchKey =>
      $composableBuilder(column: $table.searchKey, builder: (column) => column);

  GeneratedColumn<int> get priceLak =>
      $composableBuilder(column: $table.priceLak, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<String> get stationId =>
      $composableBuilder(column: $table.stationId, builder: (column) => column);

  GeneratedColumn<String> get thumbnailKey => $composableBuilder(
    column: $table.thumbnailKey,
    builder: (column) => column,
  );

  GeneratedColumn<int> get available =>
      $composableBuilder(column: $table.available, builder: (column) => column);

  GeneratedColumn<int> get archived =>
      $composableBuilder(column: $table.archived, builder: (column) => column);
}

class $LocalProductsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          LocalProducts,
          LocalProduct,
          $LocalProductsFilterComposer,
          $LocalProductsOrderingComposer,
          $LocalProductsAnnotationComposer,
          $LocalProductsCreateCompanionBuilder,
          $LocalProductsUpdateCompanionBuilder,
          (
            LocalProduct,
            BaseReferences<_$LocalDatabase, LocalProducts, LocalProduct>,
          ),
          LocalProduct,
          PrefetchHooks Function()
        > {
  $LocalProductsTableManager(_$LocalDatabase db, LocalProducts table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LocalProductsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LocalProductsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LocalProductsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> productId = const Value.absent(),
                Value<String> categoryId = const Value.absent(),
                Value<String> sku = const Value.absent(),
                Value<String> skuKey = const Value.absent(),
                Value<String> nameLo = const Value.absent(),
                Value<String> nameEn = const Value.absent(),
                Value<String> nameTh = const Value.absent(),
                Value<String> searchKey = const Value.absent(),
                Value<int> priceLak = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<String> stationId = const Value.absent(),
                Value<String?> thumbnailKey = const Value.absent(),
                Value<int> available = const Value.absent(),
                Value<int> archived = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalProductsCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                categoryId: categoryId,
                sku: sku,
                skuKey: skuKey,
                nameLo: nameLo,
                nameEn: nameEn,
                nameTh: nameTh,
                searchKey: searchKey,
                priceLak: priceLak,
                version: version,
                stationId: stationId,
                thumbnailKey: thumbnailKey,
                available: available,
                archived: archived,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String productId,
                required String categoryId,
                required String sku,
                required String skuKey,
                required String nameLo,
                required String nameEn,
                required String nameTh,
                required String searchKey,
                required int priceLak,
                required int version,
                required String stationId,
                Value<String?> thumbnailKey = const Value.absent(),
                required int available,
                required int archived,
                Value<int> rowid = const Value.absent(),
              }) => LocalProductsCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                categoryId: categoryId,
                sku: sku,
                skuKey: skuKey,
                nameLo: nameLo,
                nameEn: nameEn,
                nameTh: nameTh,
                searchKey: searchKey,
                priceLak: priceLak,
                version: version,
                stationId: stationId,
                thumbnailKey: thumbnailKey,
                available: available,
                archived: archived,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LocalProducts, LocalProduct>(table),
                  BaseReferences<_$LocalDatabase, LocalProducts, LocalProduct>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $LocalProductsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      LocalProducts,
      LocalProduct,
      $LocalProductsFilterComposer,
      $LocalProductsOrderingComposer,
      $LocalProductsAnnotationComposer,
      $LocalProductsCreateCompanionBuilder,
      $LocalProductsUpdateCompanionBuilder,
      (
        LocalProduct,
        BaseReferences<_$LocalDatabase, LocalProducts, LocalProduct>,
      ),
      LocalProduct,
      PrefetchHooks Function()
    >;
typedef $LocalModifierGroupsCreateCompanionBuilder =
    LocalModifierGroupsCompanion Function({
      required String tenantId,
      required String storeId,
      required String userId,
      required String productId,
      required String groupId,
      required String name,
      required int minOptions,
      required int maxOptions,
      required int version,
      Value<int> rowid,
    });
typedef $LocalModifierGroupsUpdateCompanionBuilder =
    LocalModifierGroupsCompanion Function({
      Value<String> tenantId,
      Value<String> storeId,
      Value<String> userId,
      Value<String> productId,
      Value<String> groupId,
      Value<String> name,
      Value<int> minOptions,
      Value<int> maxOptions,
      Value<int> version,
      Value<int> rowid,
    });

class $LocalModifierGroupsFilterComposer
    extends Composer<_$LocalDatabase, LocalModifierGroups> {
  $LocalModifierGroupsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get minOptions => $composableBuilder(
    column: $table.minOptions,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get maxOptions => $composableBuilder(
    column: $table.maxOptions,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );
}

class $LocalModifierGroupsOrderingComposer
    extends Composer<_$LocalDatabase, LocalModifierGroups> {
  $LocalModifierGroupsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get minOptions => $composableBuilder(
    column: $table.minOptions,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get maxOptions => $composableBuilder(
    column: $table.maxOptions,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );
}

class $LocalModifierGroupsAnnotationComposer
    extends Composer<_$LocalDatabase, LocalModifierGroups> {
  $LocalModifierGroupsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get productId =>
      $composableBuilder(column: $table.productId, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get minOptions => $composableBuilder(
    column: $table.minOptions,
    builder: (column) => column,
  );

  GeneratedColumn<int> get maxOptions => $composableBuilder(
    column: $table.maxOptions,
    builder: (column) => column,
  );

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);
}

class $LocalModifierGroupsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          LocalModifierGroups,
          LocalModifierGroup,
          $LocalModifierGroupsFilterComposer,
          $LocalModifierGroupsOrderingComposer,
          $LocalModifierGroupsAnnotationComposer,
          $LocalModifierGroupsCreateCompanionBuilder,
          $LocalModifierGroupsUpdateCompanionBuilder,
          (
            LocalModifierGroup,
            BaseReferences<
              _$LocalDatabase,
              LocalModifierGroups,
              LocalModifierGroup
            >,
          ),
          LocalModifierGroup,
          PrefetchHooks Function()
        > {
  $LocalModifierGroupsTableManager(
    _$LocalDatabase db,
    LocalModifierGroups table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LocalModifierGroupsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LocalModifierGroupsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LocalModifierGroupsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> productId = const Value.absent(),
                Value<String> groupId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> minOptions = const Value.absent(),
                Value<int> maxOptions = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalModifierGroupsCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                groupId: groupId,
                name: name,
                minOptions: minOptions,
                maxOptions: maxOptions,
                version: version,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String productId,
                required String groupId,
                required String name,
                required int minOptions,
                required int maxOptions,
                required int version,
                Value<int> rowid = const Value.absent(),
              }) => LocalModifierGroupsCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                groupId: groupId,
                name: name,
                minOptions: minOptions,
                maxOptions: maxOptions,
                version: version,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LocalModifierGroups, LocalModifierGroup>(table),
                  BaseReferences<
                    _$LocalDatabase,
                    LocalModifierGroups,
                    LocalModifierGroup
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $LocalModifierGroupsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      LocalModifierGroups,
      LocalModifierGroup,
      $LocalModifierGroupsFilterComposer,
      $LocalModifierGroupsOrderingComposer,
      $LocalModifierGroupsAnnotationComposer,
      $LocalModifierGroupsCreateCompanionBuilder,
      $LocalModifierGroupsUpdateCompanionBuilder,
      (
        LocalModifierGroup,
        BaseReferences<
          _$LocalDatabase,
          LocalModifierGroups,
          LocalModifierGroup
        >,
      ),
      LocalModifierGroup,
      PrefetchHooks Function()
    >;
typedef $LocalModifierOptionsCreateCompanionBuilder =
    LocalModifierOptionsCompanion Function({
      required String tenantId,
      required String storeId,
      required String userId,
      required String productId,
      required String groupId,
      required String optionId,
      required String name,
      required int addPriceLak,
      required int version,
      Value<int> rowid,
    });
typedef $LocalModifierOptionsUpdateCompanionBuilder =
    LocalModifierOptionsCompanion Function({
      Value<String> tenantId,
      Value<String> storeId,
      Value<String> userId,
      Value<String> productId,
      Value<String> groupId,
      Value<String> optionId,
      Value<String> name,
      Value<int> addPriceLak,
      Value<int> version,
      Value<int> rowid,
    });

class $LocalModifierOptionsFilterComposer
    extends Composer<_$LocalDatabase, LocalModifierOptions> {
  $LocalModifierOptionsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get optionId => $composableBuilder(
    column: $table.optionId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get addPriceLak => $composableBuilder(
    column: $table.addPriceLak,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );
}

class $LocalModifierOptionsOrderingComposer
    extends Composer<_$LocalDatabase, LocalModifierOptions> {
  $LocalModifierOptionsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get optionId => $composableBuilder(
    column: $table.optionId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get addPriceLak => $composableBuilder(
    column: $table.addPriceLak,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );
}

class $LocalModifierOptionsAnnotationComposer
    extends Composer<_$LocalDatabase, LocalModifierOptions> {
  $LocalModifierOptionsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get productId =>
      $composableBuilder(column: $table.productId, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get optionId =>
      $composableBuilder(column: $table.optionId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get addPriceLak => $composableBuilder(
    column: $table.addPriceLak,
    builder: (column) => column,
  );

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);
}

class $LocalModifierOptionsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          LocalModifierOptions,
          LocalModifierOption,
          $LocalModifierOptionsFilterComposer,
          $LocalModifierOptionsOrderingComposer,
          $LocalModifierOptionsAnnotationComposer,
          $LocalModifierOptionsCreateCompanionBuilder,
          $LocalModifierOptionsUpdateCompanionBuilder,
          (
            LocalModifierOption,
            BaseReferences<
              _$LocalDatabase,
              LocalModifierOptions,
              LocalModifierOption
            >,
          ),
          LocalModifierOption,
          PrefetchHooks Function()
        > {
  $LocalModifierOptionsTableManager(
    _$LocalDatabase db,
    LocalModifierOptions table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LocalModifierOptionsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LocalModifierOptionsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LocalModifierOptionsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> productId = const Value.absent(),
                Value<String> groupId = const Value.absent(),
                Value<String> optionId = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> addPriceLak = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalModifierOptionsCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                groupId: groupId,
                optionId: optionId,
                name: name,
                addPriceLak: addPriceLak,
                version: version,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String productId,
                required String groupId,
                required String optionId,
                required String name,
                required int addPriceLak,
                required int version,
                Value<int> rowid = const Value.absent(),
              }) => LocalModifierOptionsCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                productId: productId,
                groupId: groupId,
                optionId: optionId,
                name: name,
                addPriceLak: addPriceLak,
                version: version,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LocalModifierOptions, LocalModifierOption>(table),
                  BaseReferences<
                    _$LocalDatabase,
                    LocalModifierOptions,
                    LocalModifierOption
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $LocalModifierOptionsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      LocalModifierOptions,
      LocalModifierOption,
      $LocalModifierOptionsFilterComposer,
      $LocalModifierOptionsOrderingComposer,
      $LocalModifierOptionsAnnotationComposer,
      $LocalModifierOptionsCreateCompanionBuilder,
      $LocalModifierOptionsUpdateCompanionBuilder,
      (
        LocalModifierOption,
        BaseReferences<
          _$LocalDatabase,
          LocalModifierOptions,
          LocalModifierOption
        >,
      ),
      LocalModifierOption,
      PrefetchHooks Function()
    >;
typedef $LocalDraftsCreateCompanionBuilder = LocalDraftsCompanion Function({
  required String tenantId,
  required String storeId,
  required String userId,
  required String draftId,
  Value<String?> targetTicketId,
  Value<String?> newTicketName,
  required String state,
  required int createdAtMs,
  required int updatedAtMs,
  Value<int> rowid,
});
typedef $LocalDraftsUpdateCompanionBuilder = LocalDraftsCompanion Function({
  Value<String> tenantId,
  Value<String> storeId,
  Value<String> userId,
  Value<String> draftId,
  Value<String?> targetTicketId,
  Value<String?> newTicketName,
  Value<String> state,
  Value<int> createdAtMs,
  Value<int> updatedAtMs,
  Value<int> rowid,
});

class $LocalDraftsFilterComposer
    extends Composer<_$LocalDatabase, LocalDrafts> {
  $LocalDraftsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get draftId => $composableBuilder(
    column: $table.draftId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get targetTicketId => $composableBuilder(
    column: $table.targetTicketId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get newTicketName => $composableBuilder(
    column: $table.newTicketName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAtMs => $composableBuilder(
    column: $table.createdAtMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => ColumnFilters(column),
  );
}

class $LocalDraftsOrderingComposer
    extends Composer<_$LocalDatabase, LocalDrafts> {
  $LocalDraftsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get draftId => $composableBuilder(
    column: $table.draftId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get targetTicketId => $composableBuilder(
    column: $table.targetTicketId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get newTicketName => $composableBuilder(
    column: $table.newTicketName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAtMs => $composableBuilder(
    column: $table.createdAtMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => ColumnOrderings(column),
  );
}

class $LocalDraftsAnnotationComposer
    extends Composer<_$LocalDatabase, LocalDrafts> {
  $LocalDraftsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get draftId =>
      $composableBuilder(column: $table.draftId, builder: (column) => column);

  GeneratedColumn<String> get targetTicketId => $composableBuilder(
    column: $table.targetTicketId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get newTicketName => $composableBuilder(
    column: $table.newTicketName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<int> get createdAtMs => $composableBuilder(
    column: $table.createdAtMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAtMs => $composableBuilder(
    column: $table.updatedAtMs,
    builder: (column) => column,
  );
}

class $LocalDraftsTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          LocalDrafts,
          LocalDraft,
          $LocalDraftsFilterComposer,
          $LocalDraftsOrderingComposer,
          $LocalDraftsAnnotationComposer,
          $LocalDraftsCreateCompanionBuilder,
          $LocalDraftsUpdateCompanionBuilder,
          (
            LocalDraft,
            BaseReferences<_$LocalDatabase, LocalDrafts, LocalDraft>,
          ),
          LocalDraft,
          PrefetchHooks Function()
        > {
  $LocalDraftsTableManager(_$LocalDatabase db, LocalDrafts table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $LocalDraftsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $LocalDraftsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $LocalDraftsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> draftId = const Value.absent(),
                Value<String?> targetTicketId = const Value.absent(),
                Value<String?> newTicketName = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> createdAtMs = const Value.absent(),
                Value<int> updatedAtMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LocalDraftsCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                draftId: draftId,
                targetTicketId: targetTicketId,
                newTicketName: newTicketName,
                state: state,
                createdAtMs: createdAtMs,
                updatedAtMs: updatedAtMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String draftId,
                Value<String?> targetTicketId = const Value.absent(),
                Value<String?> newTicketName = const Value.absent(),
                required String state,
                required int createdAtMs,
                required int updatedAtMs,
                Value<int> rowid = const Value.absent(),
              }) => LocalDraftsCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                draftId: draftId,
                targetTicketId: targetTicketId,
                newTicketName: newTicketName,
                state: state,
                createdAtMs: createdAtMs,
                updatedAtMs: updatedAtMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<LocalDrafts, LocalDraft>(table),
                  BaseReferences<_$LocalDatabase, LocalDrafts, LocalDraft>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $LocalDraftsProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      LocalDrafts,
      LocalDraft,
      $LocalDraftsFilterComposer,
      $LocalDraftsOrderingComposer,
      $LocalDraftsAnnotationComposer,
      $LocalDraftsCreateCompanionBuilder,
      $LocalDraftsUpdateCompanionBuilder,
      (LocalDraft, BaseReferences<_$LocalDatabase, LocalDrafts, LocalDraft>),
      LocalDraft,
      PrefetchHooks Function()
    >;
typedef $DraftLinesCreateCompanionBuilder = DraftLinesCompanion Function({
  required String tenantId,
  required String storeId,
  required String userId,
  required String draftId,
  required String lineId,
  required String productId,
  required String productName,
  required int catalogVersion,
  required String stationId,
  required int unitBaseLak,
  required int unitModifierLak,
  required String modifierSnapshotJson,
  required String note,
  required int quantity,
  Value<int> rowid,
});
typedef $DraftLinesUpdateCompanionBuilder = DraftLinesCompanion Function({
  Value<String> tenantId,
  Value<String> storeId,
  Value<String> userId,
  Value<String> draftId,
  Value<String> lineId,
  Value<String> productId,
  Value<String> productName,
  Value<int> catalogVersion,
  Value<String> stationId,
  Value<int> unitBaseLak,
  Value<int> unitModifierLak,
  Value<String> modifierSnapshotJson,
  Value<String> note,
  Value<int> quantity,
  Value<int> rowid,
});

class $DraftLinesFilterComposer extends Composer<_$LocalDatabase, DraftLines> {
  $DraftLinesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get draftId => $composableBuilder(
    column: $table.draftId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lineId => $composableBuilder(
    column: $table.lineId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get productName => $composableBuilder(
    column: $table.productName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get catalogVersion => $composableBuilder(
    column: $table.catalogVersion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unitBaseLak => $composableBuilder(
    column: $table.unitBaseLak,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get unitModifierLak => $composableBuilder(
    column: $table.unitModifierLak,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get modifierSnapshotJson => $composableBuilder(
    column: $table.modifierSnapshotJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnFilters(column),
  );
}

class $DraftLinesOrderingComposer
    extends Composer<_$LocalDatabase, DraftLines> {
  $DraftLinesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tenantId => $composableBuilder(
    column: $table.tenantId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get storeId => $composableBuilder(
    column: $table.storeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get draftId => $composableBuilder(
    column: $table.draftId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lineId => $composableBuilder(
    column: $table.lineId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productId => $composableBuilder(
    column: $table.productId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get productName => $composableBuilder(
    column: $table.productName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get catalogVersion => $composableBuilder(
    column: $table.catalogVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stationId => $composableBuilder(
    column: $table.stationId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unitBaseLak => $composableBuilder(
    column: $table.unitBaseLak,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get unitModifierLak => $composableBuilder(
    column: $table.unitModifierLak,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get modifierSnapshotJson => $composableBuilder(
    column: $table.modifierSnapshotJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get quantity => $composableBuilder(
    column: $table.quantity,
    builder: (column) => ColumnOrderings(column),
  );
}

class $DraftLinesAnnotationComposer
    extends Composer<_$LocalDatabase, DraftLines> {
  $DraftLinesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tenantId =>
      $composableBuilder(column: $table.tenantId, builder: (column) => column);

  GeneratedColumn<String> get storeId =>
      $composableBuilder(column: $table.storeId, builder: (column) => column);

  GeneratedColumn<String> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get draftId =>
      $composableBuilder(column: $table.draftId, builder: (column) => column);

  GeneratedColumn<String> get lineId =>
      $composableBuilder(column: $table.lineId, builder: (column) => column);

  GeneratedColumn<String> get productId =>
      $composableBuilder(column: $table.productId, builder: (column) => column);

  GeneratedColumn<String> get productName => $composableBuilder(
    column: $table.productName,
    builder: (column) => column,
  );

  GeneratedColumn<int> get catalogVersion => $composableBuilder(
    column: $table.catalogVersion,
    builder: (column) => column,
  );

  GeneratedColumn<String> get stationId =>
      $composableBuilder(column: $table.stationId, builder: (column) => column);

  GeneratedColumn<int> get unitBaseLak => $composableBuilder(
    column: $table.unitBaseLak,
    builder: (column) => column,
  );

  GeneratedColumn<int> get unitModifierLak => $composableBuilder(
    column: $table.unitModifierLak,
    builder: (column) => column,
  );

  GeneratedColumn<String> get modifierSnapshotJson => $composableBuilder(
    column: $table.modifierSnapshotJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<int> get quantity =>
      $composableBuilder(column: $table.quantity, builder: (column) => column);
}

class $DraftLinesTableManager
    extends
        RootTableManager<
          _$LocalDatabase,
          DraftLines,
          DraftLine,
          $DraftLinesFilterComposer,
          $DraftLinesOrderingComposer,
          $DraftLinesAnnotationComposer,
          $DraftLinesCreateCompanionBuilder,
          $DraftLinesUpdateCompanionBuilder,
          (DraftLine, BaseReferences<_$LocalDatabase, DraftLines, DraftLine>),
          DraftLine,
          PrefetchHooks Function()
        > {
  $DraftLinesTableManager(_$LocalDatabase db, DraftLines table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $DraftLinesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $DraftLinesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $DraftLinesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tenantId = const Value.absent(),
                Value<String> storeId = const Value.absent(),
                Value<String> userId = const Value.absent(),
                Value<String> draftId = const Value.absent(),
                Value<String> lineId = const Value.absent(),
                Value<String> productId = const Value.absent(),
                Value<String> productName = const Value.absent(),
                Value<int> catalogVersion = const Value.absent(),
                Value<String> stationId = const Value.absent(),
                Value<int> unitBaseLak = const Value.absent(),
                Value<int> unitModifierLak = const Value.absent(),
                Value<String> modifierSnapshotJson = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<int> quantity = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DraftLinesCompanion(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                draftId: draftId,
                lineId: lineId,
                productId: productId,
                productName: productName,
                catalogVersion: catalogVersion,
                stationId: stationId,
                unitBaseLak: unitBaseLak,
                unitModifierLak: unitModifierLak,
                modifierSnapshotJson: modifierSnapshotJson,
                note: note,
                quantity: quantity,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tenantId,
                required String storeId,
                required String userId,
                required String draftId,
                required String lineId,
                required String productId,
                required String productName,
                required int catalogVersion,
                required String stationId,
                required int unitBaseLak,
                required int unitModifierLak,
                required String modifierSnapshotJson,
                required String note,
                required int quantity,
                Value<int> rowid = const Value.absent(),
              }) => DraftLinesCompanion.insert(
                tenantId: tenantId,
                storeId: storeId,
                userId: userId,
                draftId: draftId,
                lineId: lineId,
                productId: productId,
                productName: productName,
                catalogVersion: catalogVersion,
                stationId: stationId,
                unitBaseLak: unitBaseLak,
                unitModifierLak: unitModifierLak,
                modifierSnapshotJson: modifierSnapshotJson,
                note: note,
                quantity: quantity,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<DraftLines, DraftLine>(table),
                  BaseReferences<_$LocalDatabase, DraftLines, DraftLine>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $DraftLinesProcessedTableManager =
    ProcessedTableManager<
      _$LocalDatabase,
      DraftLines,
      DraftLine,
      $DraftLinesFilterComposer,
      $DraftLinesOrderingComposer,
      $DraftLinesAnnotationComposer,
      $DraftLinesCreateCompanionBuilder,
      $DraftLinesUpdateCompanionBuilder,
      (DraftLine, BaseReferences<_$LocalDatabase, DraftLines, DraftLine>),
      DraftLine,
      PrefetchHooks Function()
    >;

class $LocalDatabaseManager {
  final _$LocalDatabase _db;
  $LocalDatabaseManager(this._db);
  $LocalCategoriesTableManager get localCategories =>
      $LocalCategoriesTableManager(_db, _db.localCategories);
  $LocalProductsTableManager get localProducts =>
      $LocalProductsTableManager(_db, _db.localProducts);
  $LocalModifierGroupsTableManager get localModifierGroups =>
      $LocalModifierGroupsTableManager(_db, _db.localModifierGroups);
  $LocalModifierOptionsTableManager get localModifierOptions =>
      $LocalModifierOptionsTableManager(_db, _db.localModifierOptions);
  $LocalDraftsTableManager get localDrafts =>
      $LocalDraftsTableManager(_db, _db.localDrafts);
  $DraftLinesTableManager get draftLines =>
      $DraftLinesTableManager(_db, _db.draftLines);
}
