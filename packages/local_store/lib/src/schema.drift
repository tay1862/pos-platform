-- FND-03 local SQLite schema contract, synthetic data only.
-- Drift's versioned migration will execute this schema; enable foreign keys on
-- every connection before opening it. No credentials or confirmed sale records.
CREATE TABLE local_categories (
  tenant_id TEXT NOT NULL CHECK(length(tenant_id)>0),
  store_id TEXT NOT NULL CHECK(length(store_id)>0),
  user_id TEXT NOT NULL CHECK(length(user_id)>0),
  category_id TEXT NOT NULL CHECK(length(category_id)>0),
  name TEXT NOT NULL CHECK(length(trim(name))>0),
  version INTEGER NOT NULL CHECK(version>0),
  PRIMARY KEY (tenant_id, store_id, user_id, category_id)
) STRICT;

CREATE TABLE local_products (
  tenant_id TEXT NOT NULL,
  store_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  product_id TEXT NOT NULL CHECK(length(product_id)>0),
  category_id TEXT NOT NULL,
  sku TEXT NOT NULL CHECK(length(trim(sku))>0),
  sku_key TEXT NOT NULL CHECK(length(sku_key)>0),
  name_lo TEXT NOT NULL CHECK(length(trim(name_lo))>0),
  name_en TEXT NOT NULL,
  name_th TEXT NOT NULL,
  search_key TEXT NOT NULL,
  price_lak INTEGER NOT NULL CHECK(price_lak BETWEEN 0 AND 9007199254740991),
  version INTEGER NOT NULL CHECK(version>0),
  station_id TEXT NOT NULL CHECK(length(station_id)>0),
  thumbnail_key TEXT,
  available INTEGER NOT NULL CHECK(available IN (0,1)),
  archived INTEGER NOT NULL CHECK(archived IN (0,1)),
  PRIMARY KEY (tenant_id, store_id, user_id, product_id),
  UNIQUE (tenant_id, store_id, user_id, sku_key),
  FOREIGN KEY (tenant_id,store_id,user_id,category_id)
    REFERENCES local_categories(tenant_id,store_id,user_id,category_id)
    ON DELETE RESTRICT
) STRICT;
CREATE INDEX local_products_category_order ON local_products
  (tenant_id,store_id,user_id,archived,category_id,name_lo,product_id);
CREATE INDEX local_products_name_order ON local_products
  (tenant_id,store_id,user_id,archived,name_lo,product_id);

CREATE TABLE local_modifier_groups (
  tenant_id TEXT NOT NULL,
  store_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  group_id TEXT NOT NULL CHECK(length(group_id)>0),
  name TEXT NOT NULL CHECK(length(trim(name))>0),
  min_options INTEGER NOT NULL CHECK(min_options>=0),
  max_options INTEGER NOT NULL CHECK(max_options>=min_options),
  version INTEGER NOT NULL CHECK(version>0),
  PRIMARY KEY (tenant_id,store_id,user_id,product_id,group_id),
  FOREIGN KEY (tenant_id,store_id,user_id,product_id)
    REFERENCES local_products(tenant_id,store_id,user_id,product_id)
    ON DELETE CASCADE
) STRICT;

CREATE TABLE local_modifier_options (
  tenant_id TEXT NOT NULL,
  store_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  product_id TEXT NOT NULL,
  group_id TEXT NOT NULL,
  option_id TEXT NOT NULL CHECK(length(option_id)>0),
  name TEXT NOT NULL CHECK(length(trim(name))>0),
  add_price_lak INTEGER NOT NULL CHECK(add_price_lak BETWEEN 0 AND 9007199254740991),
  version INTEGER NOT NULL CHECK(version>0),
  PRIMARY KEY (tenant_id,store_id,user_id,product_id,group_id,option_id),
  FOREIGN KEY (tenant_id,store_id,user_id,product_id,group_id)
    REFERENCES local_modifier_groups(tenant_id,store_id,user_id,product_id,group_id)
    ON DELETE CASCADE
) STRICT;

CREATE TABLE local_drafts (
  tenant_id TEXT NOT NULL CHECK(length(tenant_id)>0),
  store_id TEXT NOT NULL CHECK(length(store_id)>0),
  user_id TEXT NOT NULL CHECK(length(user_id)>0),
  draft_id TEXT NOT NULL CHECK(length(draft_id)>0),
  target_ticket_id TEXT CHECK(target_ticket_id IS NULL OR length(trim(target_ticket_id))>0),
  new_ticket_name TEXT CHECK(new_ticket_name IS NULL OR length(trim(new_ticket_name))>0),
  state TEXT NOT NULL CHECK(state IN ('DRAFT','QUARANTINED')),
  created_at_ms INTEGER NOT NULL CHECK(created_at_ms>=0),
  updated_at_ms INTEGER NOT NULL CHECK(updated_at_ms>=created_at_ms),
  CHECK(target_ticket_id IS NULL OR new_ticket_name IS NULL),
  PRIMARY KEY (tenant_id,store_id,user_id,draft_id)
) STRICT;
CREATE INDEX local_drafts_scope_state ON local_drafts
  (tenant_id,store_id,user_id,state,updated_at_ms,draft_id);

CREATE TABLE draft_lines (
  tenant_id TEXT NOT NULL,
  store_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  draft_id TEXT NOT NULL,
  line_id TEXT NOT NULL CHECK(length(line_id)>0),
  product_id TEXT NOT NULL CHECK(length(product_id)>0),
  product_name TEXT NOT NULL CHECK(length(trim(product_name))>0),
  catalog_version INTEGER NOT NULL CHECK(catalog_version>0),
  station_id TEXT NOT NULL CHECK(length(station_id)>0),
  unit_base_lak INTEGER NOT NULL CHECK(unit_base_lak BETWEEN 0 AND 9007199254740991),
  unit_modifier_lak INTEGER NOT NULL CHECK(unit_modifier_lak BETWEEN 0 AND 9007199254740991),
  modifier_snapshot_json TEXT NOT NULL CHECK(json_valid(modifier_snapshot_json) AND json_type(modifier_snapshot_json)='array'),
  note TEXT NOT NULL,
  quantity INTEGER NOT NULL CHECK(quantity BETWEEN 1 AND 99),
  -- Each integer line total must fit the safe JSON money range. Division avoids
  -- multiplication overflow; the repository must separately check cart totals.
  CHECK(unit_base_lak <= 9007199254740991 / quantity - unit_modifier_lak),
  PRIMARY KEY (tenant_id,store_id,user_id,draft_id,line_id),
  FOREIGN KEY (tenant_id,store_id,user_id,draft_id)
    REFERENCES local_drafts(tenant_id,store_id,user_id,draft_id)
    ON DELETE RESTRICT
  -- No FK to current product: catalog replacement must retain the exact draft
  -- snapshot for explicit review rather than silently erase pending user work.
) STRICT;
