//! Private S3-compatible transport using a maintained SigV4 library. No
//! storage authority comes from caller paths; no signed request is logged.
use crate::product_media::{MAX_PRODUCT_IMAGE_BYTES, PreparedProductImage};
use pos_application::catalog::media::ProductMediaKey;
use reqwest::{
    Client, Url,
    header::{CACHE_CONTROL, CONTENT_TYPE, HeaderMap, HeaderValue, IF_NONE_MATCH},
};
use s3::{Bucket, Region, creds::Credentials};
use sha2::{Digest, Sha256};
use std::{future::Future, pin::Pin, sync::Arc, time::Duration};

const SIGNED_THUMBNAIL_SECONDS: u32 = 60;
const MAX_THUMBNAIL_BYTES: usize = 1024 * 1024;
const NETWORK_TIMEOUT: Duration = Duration::from_secs(12);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MediaStorageError {
    InvalidConfiguration,
    InvalidMedia,
    Conflict,
    Unavailable,
    // Safe diagnostic category; never include signed URL, reply body or secrets.
    ProviderStatus(u16),
}

pub struct ProductMediaS3Config {
    pub endpoint: String,
    pub bucket: String,
    pub region: String,
    pub access_key: String,
    pub secret_key: String,
    pub allow_loopback_http: bool,
}

#[derive(Clone)]
pub struct ProductMediaStorage {
    bucket: Arc<Bucket>,
    http: Client,
}

impl ProductMediaStorage {
    pub fn connect(config: ProductMediaS3Config) -> Result<Self, MediaStorageError> {
        let url =
            Url::parse(&config.endpoint).map_err(|_| MediaStorageError::InvalidConfiguration)?;
        let is_loopback = matches!(
            url.host_str(),
            Some("localhost" | "127.0.0.1" | "[::1]" | "::1")
        );
        if (url.scheme() != "https"
            && !(url.scheme() == "http" && config.allow_loopback_http && is_loopback))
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
        let credentials = Credentials::new(
            Some(&config.access_key),
            Some(&config.secret_key),
            None,
            None,
            None,
        )
        .map_err(|_| MediaStorageError::InvalidConfiguration)?;
        let region = Region::Custom {
            region: config.region,
            endpoint: url.as_str().trim_end_matches('/').to_owned(),
        };
        let bucket = Bucket::new(&config.bucket, region, credentials)
            .map_err(|_| MediaStorageError::InvalidConfiguration)?
            .with_path_style()
            .with_request_timeout(NETWORK_TIMEOUT)
            .map_err(|_| MediaStorageError::InvalidConfiguration)?;
        let http = Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(3))
            .timeout(NETWORK_TIMEOUT)
            .build()
            .map_err(|_| MediaStorageError::InvalidConfiguration)?;
        Ok(Self {
            bucket: Arc::from(bucket),
            http,
        })
    }

    pub async fn store_product_image(
        &self,
        key: ProductMediaKey,
        original: &[u8],
        prepared: &PreparedProductImage,
    ) -> Result<(), MediaStorageError> {
        store_assets(self, key, original, prepared).await
    }
    /// Call only after resolving the currently authorized exact product row.
    pub async fn signed_thumbnail(
        &self,
        key: ProductMediaKey,
    ) -> Result<String, MediaStorageError> {
        let (head, status) = self
            .bucket
            .head_object(key.thumbnail())
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        if status != 200 {
            return Err(MediaStorageError::ProviderStatus(status));
        }
        if !head
            .content_length
            .is_some_and(|n| n > 0 && n <= MAX_THUMBNAIL_BYTES as i64)
            || head.content_type.as_deref() != Some("image/jpeg")
        {
            return Err(MediaStorageError::InvalidMedia);
        }
        self.sign_get(&key.thumbnail()).await
    }
    async fn sign_get(&self, path: &str) -> Result<String, MediaStorageError> {
        self.bucket
            .presign_get(path, SIGNED_THUMBNAIL_SECONDS, None)
            .await
            .map_err(|_| MediaStorageError::Unavailable)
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

#[derive(Clone, Copy, PartialEq, Eq)]
enum CreateOutcome {
    Created,
    AlreadyExists,
}

trait ImmutableObjectTransport {
    async fn create(
        &self,
        path: &str,
        bytes: &[u8],
        mime: &'static str,
    ) -> Result<CreateOutcome, MediaStorageError>;
    async fn exact_existing(
        &self,
        path: &str,
        bytes: &[u8],
        mime: &'static str,
    ) -> Result<bool, MediaStorageError>;
}

fn create_headers(mime: &'static str) -> HeaderMap {
    let mut headers = HeaderMap::new();
    headers.insert(IF_NONE_MATCH, HeaderValue::from_static("*"));
    headers.insert(CONTENT_TYPE, HeaderValue::from_static(mime));
    headers.insert(
        CACHE_CONTROL,
        HeaderValue::from_static("private, max-age=60"),
    );
    headers
}
impl ImmutableObjectTransport for ProductMediaStorage {
    async fn create(
        &self,
        path: &str,
        bytes: &[u8],
        mime: &'static str,
    ) -> Result<CreateOutcome, MediaStorageError> {
        let headers = create_headers(mime);
        // The vetted signer binds the conditional-create and MIME headers to
        // this one internal PUT. Never return this write URL to a caller.
        let signed = self
            .bucket
            .presign_put(path, SIGNED_THUMBNAIL_SECONDS, Some(headers.clone()), None)
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        let response = self
            .http
            .put(signed)
            .headers(headers)
            .body(bytes.to_vec())
            .send()
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        match response.status().as_u16() {
            200..=299 => Ok(CreateOutcome::Created),
            409 | 412 => Ok(CreateOutcome::AlreadyExists),
            code => Err(MediaStorageError::ProviderStatus(code)),
        }
    }
    async fn exact_existing(
        &self,
        path: &str,
        bytes: &[u8],
        mime: &'static str,
    ) -> Result<bool, MediaStorageError> {
        let (head, status) = self
            .bucket
            .head_object(path)
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        if status != 200 {
            return Err(MediaStorageError::ProviderStatus(status));
        }
        if head.content_length != Some(bytes.len() as i64)
            || head.content_type.as_deref() != Some(mime)
        {
            return Ok(false);
        }
        let signed = self.sign_get(path).await?;
        let mut response = self
            .http
            .get(signed)
            .send()
            .await
            .map_err(|_| MediaStorageError::Unavailable)?;
        if response.status().as_u16() != 200 {
            return Err(MediaStorageError::ProviderStatus(
                response.status().as_u16(),
            ));
        }
        if response
            .headers()
            .get(CONTENT_TYPE)
            .and_then(|v| v.to_str().ok())
            != Some(mime)
        {
            return Ok(false);
        }
        let mut offset = 0usize;
        while let Some(chunk) = response
            .chunk()
            .await
            .map_err(|_| MediaStorageError::Unavailable)?
        {
            let end = offset
                .checked_add(chunk.len())
                .ok_or(MediaStorageError::InvalidMedia)?;
            if bytes.get(offset..end) != Some(chunk.as_ref()) {
                return Ok(false);
            }
            offset = end;
        }
        Ok(offset == bytes.len())
    }
}

async fn store_assets<T: ImmutableObjectTransport>(
    store: &T,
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
    immutable_put(store, &key.original(), original, prepared.original_mime).await?;
    immutable_put(
        store,
        &key.thumbnail(),
        &prepared.thumbnail_jpeg,
        "image/jpeg",
    )
    .await?;
    Ok(())
}
async fn immutable_put<T: ImmutableObjectTransport>(
    store: &T,
    path: &str,
    bytes: &[u8],
    mime: &'static str,
) -> Result<(), MediaStorageError> {
    match store.create(path, bytes, mime).await? {
        CreateOutcome::Created => Ok(()),
        CreateOutcome::AlreadyExists => {
            if store.exact_existing(path, bytes, mime).await? {
                Ok(())
            } else {
                Err(MediaStorageError::Conflict)
            }
        }
    }
}

/// HTTP boundary accepts only server-authorized typed keys.
pub type MediaFuture<'a, T> =
    Pin<Box<dyn Future<Output = Result<T, MediaStorageError>> + Send + 'a>>;
pub trait ProductMediaBackend: Send + Sync {
    fn store<'a>(
        &'a self,
        key: ProductMediaKey,
        original: &'a [u8],
        prepared: &'a PreparedProductImage,
    ) -> MediaFuture<'a, ()>;
    fn thumbnail(&self, key: ProductMediaKey) -> MediaFuture<'_, String>;
}
impl ProductMediaBackend for ProductMediaStorage {
    fn store<'a>(
        &'a self,
        key: ProductMediaKey,
        original: &'a [u8],
        prepared: &'a PreparedProductImage,
    ) -> MediaFuture<'a, ()> {
        Box::pin(self.store_product_image(key, original, prepared))
    }
    fn thumbnail(&self, key: ProductMediaKey) -> MediaFuture<'_, String> {
        Box::pin(self.signed_thumbnail(key))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::product_media::prepare_product_image;
    use std::{collections::HashMap, io::Cursor, sync::Mutex};
    use uuid::Uuid;
    type MemoryObject = (&'static str, Vec<u8>);
    #[derive(Default)]
    struct MemoryTransport {
        objects: Mutex<HashMap<String, MemoryObject>>,
    }
    impl ImmutableObjectTransport for MemoryTransport {
        async fn create(
            &self,
            path: &str,
            bytes: &[u8],
            mime: &'static str,
        ) -> Result<CreateOutcome, MediaStorageError> {
            let mut objects = self.objects.lock().unwrap();
            if objects.contains_key(path) {
                return Ok(CreateOutcome::AlreadyExists);
            }
            objects.insert(path.to_owned(), (mime, bytes.to_vec()));
            Ok(CreateOutcome::Created)
        }
        async fn exact_existing(
            &self,
            path: &str,
            bytes: &[u8],
            mime: &'static str,
        ) -> Result<bool, MediaStorageError> {
            Ok(self
                .objects
                .lock()
                .unwrap()
                .get(path)
                .is_some_and(|(m, b)| *m == mime && b == bytes))
        }
    }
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
        let store = MemoryTransport::default();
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
        let objects = store.objects.lock().unwrap();
        assert_eq!(objects[&key().original()].1, original);
        assert_eq!(objects[&key().thumbnail()].1, image.thumbnail_jpeg);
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
    async fn signing_uses_canonical_thumbnail_path_bounded_ttl_and_conditional_put() {
        let s =
            ProductMediaStorage::connect(synthetic_config("https://objects.example.test", false))
                .unwrap();
        let url = Url::parse(&s.sign_get(&key().thumbnail()).await.unwrap()).unwrap();
        assert_eq!(url.scheme(), "https");
        assert!(url.path().ends_with(&key().thumbnail()));
        assert!(
            url.query_pairs()
                .any(|(k, v)| k == "X-Amz-Expires" && v == "60")
        );
        let put = s
            .bucket
            .presign_put(
                key().original(),
                60,
                Some(create_headers("image/png")),
                None,
            )
            .await
            .unwrap();
        let put = Url::parse(&put).unwrap();
        assert!(
            put.query_pairs()
                .any(|(k, v)| k == "X-Amz-SignedHeaders"
                    && v.split(';').any(|h| h == "if-none-match"))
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
    let storage = ProductMediaStorage::connect(ProductMediaS3Config {
        endpoint,
        bucket: env::var("POS_QA_MEDIA_BUCKET").unwrap(),
        region: "us-east-1".into(),
        access_key: env::var("POS_QA_MEDIA_ACCESS_KEY").unwrap(),
        secret_key: env::var("POS_QA_MEDIA_SECRET_KEY").unwrap(),
        allow_loopback_http: true,
    })
    .expect("disposable S3 configuration");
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
    // A conflicting immutable write to the same key must not replace original.
    let other = vec![1, 2, 3];
    assert_eq!(
        immutable_put(&storage, &key.original(), &other, "image/png").await,
        Err(MediaStorageError::Conflict)
    );
    let url = storage
        .signed_thumbnail(key)
        .await
        .expect("signed thumbnail");
    let mut unsigned = Url::parse(&url).expect("valid signed response");
    assert_eq!(unsigned.host_str(), Some("127.0.0.1"));
    unsigned.set_query(None);
    let denied = storage.http.get(unsigned).send().await;
    assert!(denied.is_ok(), "unsigned request transport");
    assert!(
        matches!(denied.unwrap().status().as_u16(), 401 | 403 | 404),
        "private unsigned object must be denied"
    );
    let signed = storage.http.get(url).send().await;
    assert!(signed.is_ok(), "signed request transport");
    let signed = signed.unwrap();
    assert!(signed.status().is_success());
    assert_eq!(
        signed
            .bytes()
            .await
            .expect("read bounded thumbnail")
            .as_ref(),
        prepared.thumbnail_jpeg
    );
}
