//! Catalog sale projection and server-authoritative order line snapshots.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::authentication::AuthError;

pub mod editing;
pub mod media;

pub const MAX_LAK: i64 = 9_007_199_254_740_991;
const MAX_UNITS_PER_LINE: u32 = 100;

#[derive(Debug, PartialEq, Eq)]
pub enum CatalogError {
    Auth(AuthError),
    NotFound,
    VersionConflict,
    PriceChanged,
    RouteChanged,
    ProductUnavailable,
    ModifierSelectionInvalid,
    CatalogRuleViolation,
}

impl From<AuthError> for CatalogError {
    fn from(error: AuthError) -> Self {
        Self::Auth(error)
    }
}

pub type CatalogResult<T> = Result<T, CatalogError>;

#[derive(Deserialize, Serialize)]
pub struct SalesCatalog {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
    pub catalog_version: i64,
    pub routing_version: i64,
    pub cursor: i64,
    pub permission_epoch: i64,
    pub currency: String,
    pub categories: Vec<Category>,
    pub products: Vec<Product>,
    pub modifier_groups: Vec<ModifierGroup>,
    pub tax_profiles: Vec<TaxProfile>,
}

#[derive(Deserialize, Serialize)]
pub struct Category {
    pub id: Uuid,
    pub name: String,
    pub sort_order: i32,
    pub version: i64,
}

#[derive(Deserialize, Serialize)]
pub struct Product {
    pub id: Uuid,
    pub category_id: Uuid,
    pub name: String,
    pub sku: String,
    pub barcode: Option<String>,
    pub image_key: Option<String>,
    pub effective_base_price_lak: i64,
    pub available: bool,
    pub version: i64,
    pub store_version: i64,
    pub tax_profile_id: Option<Uuid>,
    pub modifier_group_ids: Vec<Uuid>,
    pub route: SaleRoute,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct TaxProfile {
    pub id: Uuid,
    pub name: String,
    pub rate_bps: i32,
    pub inclusive: bool,
    pub rounding_policy: String,
    pub version: i64,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Modifier {
    pub id: Uuid,
    pub name: String,
    pub price_delta_lak: i64,
}

#[derive(Deserialize, Serialize)]
pub struct ModifierGroup {
    pub id: Uuid,
    pub name: String,
    pub min_select: i32,
    pub max_select: i32,
    pub version: i64,
    pub options: Vec<Modifier>,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SaleRoute {
    Station {
        station_id: Uuid,
        target_seconds: i32,
        version: i64,
    },
    NoProduction {
        version: i64,
    },
    Unconfigured {
        version: i64,
    },
}

impl SaleRoute {
    fn version(&self) -> i64 {
        match self {
            Self::Station { version, .. }
            | Self::NoProduction { version }
            | Self::Unconfigured { version } => *version,
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SaleItem {
    pub product_id: Uuid,
    pub quantity: u32,
    pub expected_unit_price_lak: i64,
    pub expected_route_version: i64,
    pub modifier_option_ids: Vec<Uuid>,
}

#[derive(Clone, Serialize)]
pub struct SelectedModifier {
    pub group_id: Uuid,
    pub group_version: i64,
    pub option: Modifier,
}

#[derive(Serialize)]
pub struct CatalogLine {
    pub product_id: Uuid,
    pub product_name: String,
    pub sku: String,
    pub quantity: u32,
    pub catalog_version: i64,
    pub base_unit_price_lak: i64,
    pub unit_price_lak: i64,
    pub modifiers: Vec<SelectedModifier>,
    pub tax_profile: Option<TaxProfile>,
    pub route: SaleRoute,
}

impl SalesCatalog {
    pub fn resolve(
        &self,
        expected_catalog_version: i64,
        input: &SaleItem,
    ) -> CatalogResult<CatalogLine> {
        if expected_catalog_version < 1
            || input.expected_route_version < 1
            || !(1..=MAX_UNITS_PER_LINE).contains(&input.quantity)
            || !(0..=MAX_LAK).contains(&input.expected_unit_price_lak)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let product = self
            .products
            .iter()
            .find(|product| product.id == input.product_id && product.available)
            .ok_or(CatalogError::ProductUnavailable)?;
        let modifiers = self.select_modifiers(product, &input.modifier_option_ids)?;
        let raw = modifiers.iter().fold(
            i128::from(product.effective_base_price_lak),
            |price, selected| price + i128::from(selected.option.price_delta_lak),
        );
        let unit_price_lak = i64::try_from(raw)
            .ok()
            .filter(|price| (0..=MAX_LAK).contains(price))
            .ok_or(CatalogError::ModifierSelectionInvalid)?;
        if unit_price_lak != input.expected_unit_price_lak {
            return Err(CatalogError::PriceChanged);
        }
        if matches!(product.route, SaleRoute::Unconfigured { .. })
            || product.route.version() != input.expected_route_version
        {
            return Err(CatalogError::RouteChanged);
        }
        if self.catalog_version != expected_catalog_version {
            return Err(CatalogError::VersionConflict);
        }
        if unit_price_lak
            .checked_mul(i64::from(input.quantity))
            .is_none_or(|total| total > MAX_LAK)
        {
            return Err(AuthError::InvalidRequest.into());
        }
        let tax_profile = product
            .tax_profile_id
            .map(|id| {
                self.tax_profiles
                    .iter()
                    .find(|profile| profile.id == id)
                    .cloned()
                    .ok_or(AuthError::Unavailable)
            })
            .transpose()?;
        // A historical or legacy profile that FIN-01 cannot interpret must never
        // become another committed order snapshot. The owner can fix current
        // catalog configuration without rewriting immutable prior order lines.
        if let Some(profile) = &tax_profile {
            crate::finance::tax_policy_from_profile(profile)
                .map_err(|_| CatalogError::CatalogRuleViolation)?;
        }
        Ok(CatalogLine {
            product_id: product.id,
            product_name: product.name.clone(),
            sku: product.sku.clone(),
            quantity: input.quantity,
            catalog_version: self.catalog_version,
            base_unit_price_lak: product.effective_base_price_lak,
            unit_price_lak,
            modifiers,
            tax_profile,
            route: product.route.clone(),
        })
    }

    fn select_modifiers(
        &self,
        product: &Product,
        supplied: &[Uuid],
    ) -> CatalogResult<Vec<SelectedModifier>> {
        let mut selected = Vec::with_capacity(supplied.len());
        for group_id in &product.modifier_group_ids {
            let group = self
                .modifier_groups
                .iter()
                .find(|group| group.id == *group_id)
                .ok_or(AuthError::Unavailable)?;
            let before = selected.len();
            for option in &group.options {
                if supplied.contains(&option.id) {
                    selected.push(SelectedModifier {
                        group_id: group.id,
                        group_version: group.version,
                        option: option.clone(),
                    });
                }
            }
            let count = i32::try_from(selected.len() - before)
                .map_err(|_| CatalogError::ModifierSelectionInvalid)?;
            if !(group.min_select..=group.max_select).contains(&count) {
                return Err(CatalogError::ModifierSelectionInvalid);
            }
        }
        if selected.len() != supplied.len() {
            return Err(CatalogError::ModifierSelectionInvalid);
        }
        Ok(selected)
    }
}
