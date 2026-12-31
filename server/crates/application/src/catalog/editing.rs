//! Versioned catalog commands. The selected branch and actor come from the session.

use std::collections::HashSet;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    authentication::AuthError,
    authorization::Capability,
    finance::{BasisPoints, parse_rounding_policy},
};

use super::{CatalogError, CatalogResult, MAX_LAK};

pub const MAX_PRODUCT_SEARCH_CHARS: usize = 100;

/// Stable product table ordering. ID remains the backwards-compatible default.
#[derive(Clone, Copy, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ProductSort {
    #[default]
    Id,
    Name,
    Sku,
    Price,
}

#[derive(Clone, Copy, Default, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProductOrder {
    #[default]
    Asc,
    Desc,
}

/// Optional filters and ordering for the Owner's existing product configuration page.
#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProductListQuery {
    pub after: Option<Uuid>,
    pub limit: Option<u16>,
    pub query: Option<String>,
    pub category_id: Option<Uuid>,
    pub archived: Option<bool>,
    pub available: Option<bool>,
    pub sort: Option<ProductSort>,
    pub order: Option<ProductOrder>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct CategoryInput {
    pub name: String,
    pub sort_order: i32,
    pub archived: bool,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ProductInput {
    pub name: String,
    pub sku: String,
    pub category_id: Uuid,
    pub barcode: Option<String>,
    pub image_key: Option<String>,
    pub base_price_lak: i64,
    pub tax_profile_id: Option<Uuid>,
    pub modifier_group_ids: Vec<Uuid>,
    pub archived: bool,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct TaxInput {
    pub name: String,
    pub rate_bps: i32,
    pub inclusive: bool,
    pub rounding_policy: String,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ModifierInput {
    pub id: Uuid,
    pub name: String,
    pub price_delta_lak: i64,
    pub active: bool,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ModifierGroupInput {
    pub name: String,
    pub min_select: i32,
    pub max_select: i32,
    pub options: Vec<ModifierInput>,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum BranchPrice {
    Base,
    Override { price_lak: i64 },
}

impl BranchPrice {
    pub fn value(&self) -> Option<i64> {
        match self {
            Self::Base => None,
            Self::Override { price_lak } => Some(*price_lak),
        }
    }
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct AvailabilityInput {
    pub available: bool,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum RouteTarget {
    Category,
    Product,
}

#[derive(Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum RouteInput {
    Station { station_id: Uuid },
    NoProduction,
    InheritCategory,
}

#[derive(Serialize)]
#[serde(tag = "resource", content = "data", rename_all = "snake_case")]
pub enum CatalogChange {
    Category(CategoryInput),
    Product(ProductInput),
    Tax(TaxInput),
    ModifierGroup(ModifierGroupInput),
    BranchPrice(BranchPrice),
    Availability(AvailabilityInput),
    Route {
        target: RouteTarget,
        route: RouteInput,
    },
}

impl CatalogChange {
    pub fn capability(&self) -> Capability {
        match self {
            Self::Availability(_) => Capability::CatalogAvailabilityWrite,
            Self::Route { .. } => Capability::RoutingManage,
            _ => Capability::CatalogWrite,
        }
    }

    pub fn action(&self) -> &'static str {
        match self {
            Self::Category(_) => "catalog.category_saved",
            Self::Product(_) => "catalog.product_saved",
            Self::Tax(_) => "catalog.tax_profile_saved",
            Self::ModifierGroup(_) => "catalog.modifier_group_saved",
            Self::BranchPrice(_) => "catalog.branch_price_saved",
            Self::Availability(_) => "catalog.availability_saved",
            Self::Route {
                target: RouteTarget::Category,
                ..
            } => "catalog.category_route_saved",
            Self::Route {
                target: RouteTarget::Product,
                ..
            } => "catalog.product_route_saved",
        }
    }

    pub fn normalize(&mut self) -> CatalogResult<()> {
        match self {
            Self::Category(category) => text(&mut category.name, 120)?,
            Self::Product(product) => {
                text(&mut product.name, 160)?;
                text(&mut product.sku, 80)?;
                optional_text(&mut product.barcode, 80)?;
                optional_text(&mut product.image_key, 256)?;
                if product.category_id.is_nil()
                    || product.tax_profile_id.is_some_and(|id| id.is_nil())
                    || !(0..=MAX_LAK).contains(&product.base_price_lak)
                    || !distinct_ids(product.modifier_group_ids.iter().copied())
                {
                    return Err(CatalogError::CatalogRuleViolation);
                }
            }
            Self::Tax(tax) => {
                text(&mut tax.name, 120)?;
                text(&mut tax.rounding_policy, 80)?;
                if BasisPoints::try_from_i32(tax.rate_bps).is_err()
                    || parse_rounding_policy(&tax.rounding_policy).is_err()
                {
                    return Err(CatalogError::CatalogRuleViolation);
                }
            }
            Self::ModifierGroup(group) => {
                text(&mut group.name, 120)?;
                if !distinct_ids(group.options.iter().map(|option| option.id))
                    || group.min_select < 0
                    || group.max_select < group.min_select
                    || usize::try_from(group.max_select)
                        .map_or(true, |max| max > group.options.len())
                    || usize::try_from(group.min_select).map_or(true, |min| {
                        min > group.options.iter().filter(|option| option.active).count()
                    })
                {
                    return Err(CatalogError::CatalogRuleViolation);
                }
                for option in &mut group.options {
                    text(&mut option.name, 120)?;
                    if !(-MAX_LAK..=MAX_LAK).contains(&option.price_delta_lak) {
                        return Err(CatalogError::CatalogRuleViolation);
                    }
                }
            }
            Self::BranchPrice(price) => {
                if price
                    .value()
                    .is_some_and(|value| !(0..=MAX_LAK).contains(&value))
                {
                    return Err(CatalogError::CatalogRuleViolation);
                }
            }
            Self::Route { target, route } => {
                if matches!(route, RouteInput::Station { station_id } if station_id.is_nil())
                    || matches!(
                        (target, route),
                        (RouteTarget::Category, RouteInput::InheritCategory)
                    )
                {
                    return Err(CatalogError::CatalogRuleViolation);
                }
            }
            Self::Availability(_) => {}
        }
        Ok(())
    }
}

fn distinct_ids(ids: impl Iterator<Item = Uuid>) -> bool {
    let mut seen = HashSet::new();
    ids.into_iter().all(|id| !id.is_nil() && seen.insert(id))
}

fn text(value: &mut String, maximum: usize) -> CatalogResult<()> {
    let trimmed = value.trim();
    if trimmed.is_empty()
        || trimmed.chars().count() > maximum
        || trimmed.chars().any(char::is_control)
    {
        return Err(AuthError::InvalidRequest.into());
    }
    *value = trimmed.to_owned();
    Ok(())
}

fn optional_text(value: &mut Option<String>, maximum: usize) -> CatalogResult<()> {
    if let Some(value) = value {
        text(value, maximum)?;
    }
    Ok(())
}

/// Bounded atomic shared-product patch. Fields omitted are retained.
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct BulkProductPatch {
    pub category_id: Option<Uuid>,
    pub base_price_lak: Option<i64>,
    pub archived: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch_price: Option<BranchPrice>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub available: Option<bool>,
}
impl BulkProductPatch {
    pub fn is_branch(&self) -> bool {
        self.branch_price.is_some() || self.available.is_some()
    }
    fn is_shared(&self) -> bool {
        self.category_id.is_some() || self.base_price_lak.is_some() || self.archived.is_some()
    }
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct BulkProductRow {
    pub id: Uuid,
    pub expected_version: i64,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct BulkExpectedScope {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct BulkProductUpdate {
    pub command_id: Uuid,
    pub rows: Vec<BulkProductRow>,
    pub patch: BulkProductPatch,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expected_scope: Option<BulkExpectedScope>,
}
impl BulkProductUpdate {
    pub fn normalize(&mut self) -> CatalogResult<()> {
        if self.command_id.is_nil()
            || self.expected_scope.as_ref().is_some_and(|scope| {
                scope.tenant_id.is_nil() || scope.store_id.is_nil() || !self.patch.is_branch()
            })
            || !(1..=50).contains(&self.rows.len())
            || !distinct_ids(self.rows.iter().map(|row| row.id))
            || self.rows.iter().any(|r| {
                !((if self.patch.is_branch() { 0 } else { 1 })..MAX_LAK)
                    .contains(&r.expected_version)
            })
            || self.patch.category_id.is_some_and(|id| id.is_nil())
            || self
                .patch
                .base_price_lak
                .is_some_and(|p| !(0..=MAX_LAK).contains(&p))
            || self
                .patch
                .branch_price
                .as_ref()
                .and_then(BranchPrice::value)
                .is_some_and(|p| !(0..=MAX_LAK).contains(&p))
            || self.patch.is_branch() == self.patch.is_shared()
        {
            return Err(AuthError::InvalidRequest.into());
        }
        self.rows.sort_by_key(|row| row.id);
        Ok(())
    }
}

#[cfg(test)]
mod bulk_tests {
    use super::*;
    fn input(ids: Vec<Uuid>) -> BulkProductUpdate {
        BulkProductUpdate {
            command_id: Uuid::new_v4(),
            expected_scope: None,
            rows: ids
                .into_iter()
                .map(|id| BulkProductRow {
                    id,
                    expected_version: 1,
                })
                .collect(),
            patch: BulkProductPatch {
                category_id: None,
                base_price_lak: Some(1000),
                archived: None,
                branch_price: None,
                available: None,
            },
        }
    }
    #[test]
    fn bulk_intended_scope_is_optional_for_legacy_and_valid_only_for_branch_patch() {
        let first = Uuid::from_u128(1);
        let tenant = Uuid::from_u128(2);
        let store = Uuid::from_u128(3);
        let mut command = input(vec![first]);
        assert!(
            serde_json::to_value(&command)
                .unwrap()
                .get("expected_scope")
                .is_none()
        );
        command.expected_scope = Some(BulkExpectedScope {
            tenant_id: tenant,
            store_id: store,
        });
        assert!(command.normalize().is_err());
        command.patch.base_price_lak = None;
        command.patch.available = Some(false);
        assert!(command.normalize().is_ok());
        assert_eq!(
            serde_json::to_value(&command).unwrap()["expected_scope"]["store_id"],
            serde_json::json!(store)
        );
        command.expected_scope.as_mut().unwrap().store_id = Uuid::nil();
        assert!(command.normalize().is_err());
    }
    #[test]
    fn bulk_selection_is_bounded_nonempty_unique_and_canonical() {
        let first = Uuid::from_u128(1);
        let second = Uuid::from_u128(2);
        let mut valid = input(vec![second, first]);
        valid.normalize().unwrap();
        assert_eq!(valid.rows[0].id, first);
        assert!(input(vec![first, first]).normalize().is_err());
        assert!(input(vec![]).normalize().is_err());
        assert!(input(vec![Uuid::nil()]).normalize().is_err());
        assert!(
            input((1..=51).map(Uuid::from_u128).collect())
                .normalize()
                .is_err()
        );
        valid.rows[0].expected_version = MAX_LAK;
        assert!(valid.normalize().is_err());
        let mut branch = input(vec![first]);
        branch.patch.base_price_lak = None;
        branch.patch.available = Some(false);
        branch.rows[0].expected_version = 0;
        assert!(branch.normalize().is_ok());
        branch.patch.base_price_lak = Some(10);
        assert!(branch.normalize().is_err());
    }
}
