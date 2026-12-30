//! S3-compatible private transport. This adapter never infers authority from a
//! path, provisions a bucket, or exposes storage credentials to callers.
use crate::product_media::{MAX_PRODUCT_IMAGE_BYTES, PreparedProductImage};
use object_store::{
    Attribute, Attributes, ClientOptions, ObjectStore, ObjectStoreExt, PutMode, PutOptions,
    PutPayload, RetryConfig,
    aws::{AmazonS3, AmazonS3Builder},
    path::Path,
    signer::{Method, Signer, Url},
};
use pos_application::catalog::media::ProductMediaKey;
use sha2::{Digest, Sha256};
use std::time::Duration;

const SIGNED_THUMBNAIL_SECONDS: u64 = 60;
const MAX_THUMBNAIL_BYTES: usize = 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MediaStorageError {
    InvalidConfiguration,
    InvalidMedia,
    Conflict,
    Unavailable,
}

pub struct ProductMediaS3Config {
    pub endpoint: String,
    pub bucket: String,
    pub region: String,
    pub access_key: String,
    pub secret_key: String,
    /// Only enable for an explicitly isolated loopback test server.
    pub allow_loopback_http: bool,
}

#[derive(Clone)]
pub struct ProductMediaStorage {
    backend: AmazonS3,
}

impl ProductMediaStorage {
    pub fn connect(config: ProductMediaS3Config) -> Result<Self, MediaStorageError> {
        let url =
            Url::parse(&config.endpoint).map_err(|_| MediaStorageError::InvalidConfiguration)?;
        let is_loopback = matches!(
            url.host_str(),
            Some("localhost" | "127.0.0.1" | "[::1]" | "::1")
        );
        let allow_http = config.allow_loopback_http && is_loopback;
        if (url.scheme() != "https" && !(url.scheme() == "http" && allow_http))
            || url.host_str().is_none()
            || !url.username().is_empty()
            || url.password().is_some()
            || url.query().is_some()
            || url.fragment().is_some()
            || url.path() != "/"
            || !valid_bucket(&config.bucket)
            || config.region.is_empty()
            || config.region.len() > 64
            || !config
                .region
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
            || config.access_key.is_empty()
            || config.secret_key.is_empty()
        {
            return Err(MediaStorageError::InvalidConfiguration);
        }
        let backend = AmazonS3Builder::new()
            .with_endpoint(url.as_str().trim_end_matches('/'))
            .with_bucket_name(config.bucket)
            .with_region(config.region)
            .with_access_key_id(config.access_key)
            .with_secret_access_key(config.secret_key)
            .with_virtual_hosted_style_request(false)
            .with_allow_http(allow_http)
            .with_client_options(
                ClientOptions::new()
                    .with_connect_timeout(Duration::from_secs(3))
                    .with_timeout(Duration::from_secs(12)),
            )
            .with_retry(RetryConfig {
                max_retries: 1,
                retry_timeout: Duration::from_secs(15),
                ..Default::default()
            })
            .build()
            .map_err(|_| MediaStorageError::InvalidConfiguration)?;
        Ok(Self { backend })
    }

    pub async fn store_product_image(
        &self,
        key: ProductMediaKey,
        original: &[u8],
        prepared: &PreparedProductImage,
    ) -> Result<(), MediaStorageError> {
        store_assets(&self.backend, key, original, prepared).await
    }

    /// Call only after the current product and exact key have been authorized.
    pub async fn signed_thumbnail(
        &self,
        key: ProductMediaKey,
    ) -> Result<String, MediaStorageError> {
        let path = Path::from(key.thumbnail());
        let meta = self
            .backend
            .head(&path)
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        if meta.size == 0 || meta.size > MAX_THUMBNAIL_BYTES as u64 {
            return Err(MediaStorageError::InvalidMedia);
        }
        sign_thumbnail(&self.backend, key).await
    }
}

fn valid_bucket(name: &str) -> bool {
    (3..=63).contains(&name.len())
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        && name
            .as_bytes()
            .first()
            .is_some_and(u8::is_ascii_alphanumeric)
        && name
            .as_bytes()
            .last()
            .is_some_and(u8::is_ascii_alphanumeric)
}

async fn sign_thumbnail(
    backend: &AmazonS3,
    key: ProductMediaKey,
) -> Result<String, MediaStorageError> {
    let url = backend
        .signed_url(
            Method::GET,
            &Path::from(key.thumbnail()),
            Duration::from_secs(SIGNED_THUMBNAIL_SECONDS),
        )
        .await
        .map_err(|_| MediaStorageError::Unavailable)?;
    Ok(url.to_string())
}

async fn store_assets(
    store: &dyn ObjectStore,
    key: ProductMediaKey,
    original: &[u8],
    prepared: &PreparedProductImage,
) -> Result<(), MediaStorageError> {
    let digest: [u8; 32] = Sha256::digest(original).into();
    if original.is_empty()
        || original.len() > MAX_PRODUCT_IMAGE_BYTES
        || prepared.original_sha256 != digest
        || !matches!(prepared.original_mime, "image/png" | "image/jpeg")
        || prepared.thumbnail_jpeg.is_empty()
        || prepared.thumbnail_jpeg.len() > MAX_THUMBNAIL_BYTES
    {
        return Err(MediaStorageError::InvalidMedia);
    }
    // An identical retry can recover a completed original and continue to its
    // thumbnail. Different bytes at either existing identity never overwrite.
    immutable_put(
        store,
        &Path::from(key.original()),
        original,
        prepared.original_mime,
    )
    .await?;
    immutable_put(
        store,
        &Path::from(key.thumbnail()),
        &prepared.thumbnail_jpeg,
        "image/jpeg",
    )
    .await?;
    Ok(())
}

async fn immutable_put(
    store: &dyn ObjectStore,
    path: &Path,
    bytes: &[u8],
    mime: &'static str,
) -> Result<(), MediaStorageError> {
    let mut attributes = Attributes::new();
    attributes.insert(Attribute::ContentType, mime.into());
    attributes.insert(Attribute::CacheControl, "private, max-age=60".into());
    let result = store
        .put_opts(
            path,
            PutPayload::from(bytes.to_vec()),
            PutOptions {
                mode: PutMode::Create,
                attributes,
                ..Default::default()
            },
        )
        .await;
    match result {
        Ok(_) => Ok(()),
        Err(
            object_store::Error::AlreadyExists { .. } | object_store::Error::Precondition { .. },
        ) => {
            let existing = store
                .get(path)
                .await
                .map_err(|_| MediaStorageError::Unavailable)?;
            if existing.meta.size != bytes.len() as u64
                || existing
                    .attributes
                    .get(&Attribute::ContentType)
                    .map(AsRef::as_ref)
                    != Some(mime)
            {
                return Err(MediaStorageError::Conflict);
            }
            let prior = existing
                .bytes()
                .await
                .map_err(|_| MediaStorageError::Unavailable)?;
            if prior.as_ref() != bytes {
                return Err(MediaStorageError::Conflict);
            }
            Ok(())
        }
        Err(_) => Err(MediaStorageError::Unavailable),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::product_media::prepare_product_image;
    use std::io::Cursor;
    use uuid::Uuid;
    fn key() -> ProductMediaKey {
        ProductMediaKey::new(Uuid::from_u128(1), Uuid::from_u128(2), Uuid::from_u128(3)).unwrap()
    }
    fn png(v: u8) -> Vec<u8> {
        let mut buffer = Cursor::new(Vec::new());
        image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(8, 8, image::Rgb([v, 0, 0])))
            .write_to(&mut buffer, image::ImageFormat::Png)
            .unwrap();
        buffer.into_inner()
    }
    #[tokio::test]
    async fn immutable_object_pair_replays_exact_bytes_and_rejects_different_content() {
        let store = object_store::memory::InMemory::new();
        let original = png(20);
        let image = prepare_product_image(&original).unwrap();
        store_assets(&store, key(), &original, &image)
            .await
            .unwrap();
        store_assets(&store, key(), &original, &image)
            .await
            .unwrap();
        let changed = png(70);
        let changed_image = prepare_product_image(&changed).unwrap();
        assert_eq!(
            store_assets(&store, key(), &changed, &changed_image).await,
            Err(MediaStorageError::Conflict)
        );
        assert_eq!(
            store
                .get(&Path::from(key().original()))
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            original
        );
        assert_eq!(
            store
                .get(&Path::from(key().thumbnail()))
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
                .as_ref(),
            image.thumbnail_jpeg
        );
    }
    fn synthetic_config(endpoint: &str, allow_loopback_http: bool) -> ProductMediaS3Config {
        ProductMediaS3Config {
            endpoint: endpoint.to_owned(),
            bucket: "fixture-media".into(),
            region: "us-east-1".into(),
            access_key: "fixture-access-key".into(),
            secret_key: "fixture-secret-key".into(),
            allow_loopback_http,
        }
    }
    #[tokio::test]
    async fn signing_uses_canonical_thumbnail_path_and_bounded_ttl() {
        let s =
            ProductMediaStorage::connect(synthetic_config("https://objects.example.test", false))
                .unwrap();
        let signed = sign_thumbnail(&s.backend, key()).await.unwrap();
        let url = Url::parse(&signed).unwrap();
        assert_eq!(url.scheme(), "https");
        assert!(url.path().ends_with(&key().thumbnail()));
        assert!(
            url.query_pairs()
                .any(|(k, v)| k == "X-Amz-Expires" && v == "60")
        );
        assert!(
            ProductMediaStorage::connect(synthetic_config("http://objects.example.test", true))
                .is_err()
        );
        assert!(
            ProductMediaStorage::connect(synthetic_config("http://127.0.0.1:8333", false)).is_err()
        );
        assert!(
            ProductMediaStorage::connect(synthetic_config("http://127.0.0.1:8333", true)).is_ok()
        );
    }
}

#[cfg(test)]
#[tokio::test]
#[ignore = "requires disposable private S3-compatible server on loopback"]
async fn s3_private_transport_integration() {
    use crate::product_media::prepare_product_image;
    use std::{env, io::Cursor};
    use uuid::Uuid;
    let endpoint = env::var("POS_QA_MEDIA_ENDPOINT").expect("disposable endpoint required");
    let parsed = Url::parse(&endpoint).expect("valid disposable endpoint");
    assert_eq!(parsed.host_str(), Some("127.0.0.1"));
    assert_eq!(parsed.scheme(), "http");
    let config = ProductMediaS3Config {
        endpoint,
        bucket: env::var("POS_QA_MEDIA_BUCKET").unwrap(),
        region: "us-east-1".into(),
        access_key: env::var("POS_QA_MEDIA_ACCESS_KEY").unwrap(),
        secret_key: env::var("POS_QA_MEDIA_SECRET_KEY").unwrap(),
        allow_loopback_http: true,
    };
    let storage = ProductMediaStorage::connect(config).expect("disposable S3 configuration");
    let key = ProductMediaKey::new(Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4()).unwrap();
    let mut png = Cursor::new(Vec::new());
    image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(12, 8, image::Rgb([90, 36, 17])))
        .write_to(&mut png, image::ImageFormat::Png)
        .unwrap();
    let original = png.into_inner();
    let prepared = prepare_product_image(&original).unwrap();
    storage
        .store_product_image(key, &original, &prepared)
        .await
        .expect("write private object pair");
    storage
        .store_product_image(key, &original, &prepared)
        .await
        .expect("exact storage retry");
    let url = storage
        .signed_thumbnail(key)
        .await
        .expect("signed thumbnail");
    let mut unsigned = Url::parse(&url).expect("valid signed response");
    assert_eq!(unsigned.host_str(), Some("127.0.0.1"));
    unsigned.set_query(None);
    let client = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(10))
        .build()
        .expect("HTTP client");
    let denied = client.get(unsigned).send().await;
    assert!(denied.is_ok(), "unsigned request transport");
    assert!(
        matches!(denied.unwrap().status().as_u16(), 401 | 403 | 404),
        "private unsigned object must be denied"
    );
    let signed = client.get(url).send().await;
    assert!(signed.is_ok(), "signed request transport");
    let signed = signed.unwrap();
    assert!(signed.status().is_success());
    let bytes = signed.bytes().await.expect("read bounded thumbnail");
    assert_eq!(bytes.as_ref(), prepared.thumbnail_jpeg);
}
