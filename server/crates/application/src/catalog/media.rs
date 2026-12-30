//! Canonical private product media identity. No external URL or user path can
//! be interpreted as an object key by the storage adapter.
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProductMediaKey {
    tenant: Uuid,
    product: Uuid,
    asset: Uuid,
}

impl ProductMediaKey {
    pub fn new(tenant: Uuid, product: Uuid, asset: Uuid) -> Option<Self> {
        if [tenant, product, asset].iter().any(Uuid::is_nil) {
            return None;
        }
        Some(Self {
            tenant,
            product,
            asset,
        })
    }

    pub fn thumbnail(self) -> String {
        format!(
            "tenants/{}/products/{}/assets/{}/thumbnail.jpg",
            self.tenant, self.product, self.asset
        )
    }

    pub fn original(self) -> String {
        format!(
            "tenants/{}/products/{}/assets/{}/original",
            self.tenant, self.product, self.asset
        )
    }

    /// Only a canonical thumbnail in this specific verified tenant/product
    /// scope may be resolved. Original paths are derived internally only.
    pub fn parse_thumbnail(tenant: Uuid, product: Uuid, raw: &str) -> Option<Self> {
        let mut parts = raw.split('/');
        if parts.next()? != "tenants"
            || parts.next()? != tenant.to_string()
            || parts.next()? != "products"
            || parts.next()? != product.to_string()
            || parts.next()? != "assets"
        {
            return None;
        }
        let asset = Uuid::parse_str(parts.next()?).ok()?;
        let key = Self::new(tenant, product, asset)?;
        if parts.next()? != "thumbnail.jpg" || parts.next().is_some() || key.thumbnail() != raw {
            return None;
        }
        Some(key)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn private_media_identity_is_canonical_and_bound_to_tenant_and_product() {
        let tenant = Uuid::from_u128(71);
        let product = Uuid::from_u128(72);
        let asset = Uuid::from_u128(73);
        let key = ProductMediaKey::new(tenant, product, asset).unwrap();
        assert_eq!(
            ProductMediaKey::parse_thumbnail(tenant, product, &key.thumbnail()),
            Some(key)
        );
        assert!(
            ProductMediaKey::parse_thumbnail(Uuid::from_u128(74), product, &key.thumbnail())
                .is_none()
        );
        assert!(
            ProductMediaKey::parse_thumbnail(tenant, Uuid::from_u128(74), &key.thumbnail())
                .is_none()
        );
        for bad in [
            key.original(),
            format!("{}/extra", key.thumbnail()),
            format!("https://example.test/{}", key.thumbnail()),
            key.thumbnail().replace("thumbnail.jpg", "../thumbnail.jpg"),
            key.thumbnail().replace("assets/", "assets/%2F"),
            key.thumbnail().replace("thumbnail.jpg", "thumbnail.JPG"),
            key.thumbnail()
                .replace(&asset.to_string(), &Uuid::nil().to_string()),
        ] {
            assert!(ProductMediaKey::parse_thumbnail(tenant, product, &bad).is_none());
        }
    }
}
