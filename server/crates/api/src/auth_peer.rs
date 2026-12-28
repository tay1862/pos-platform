//! Client address used by authentication rate limits.

use std::net::{IpAddr, SocketAddr};

use axum::{
    Extension, Json, Router,
    extract::{ConnectInfo, FromRequestParts},
    http::{HeaderMap, HeaderName, StatusCode, header, request::Parts},
    response::{IntoResponse, Response},
};
use uuid::Uuid;

use crate::{ErrorData, ErrorResponse};

const CLIENT_IP: HeaderName = HeaderName::from_static("x-pos-client-ip");

#[derive(Clone, Copy)]
struct TrustedAuthProxy(IpAddr);

/// Allow a known, private edge to supply the client address. The edge must overwrite the header.
pub fn with_trusted_auth_proxy(router: Router, proxy: IpAddr) -> Router {
    router.layer(Extension(TrustedAuthProxy(proxy.to_canonical())))
}

pub(crate) struct AuthClientIp(pub IpAddr);

impl<S: Send + Sync> FromRequestParts<S> for AuthClientIp {
    type Rejection = Response;

    async fn from_request_parts(parts: &mut Parts, state: &S) -> Result<Self, Self::Rejection> {
        let ConnectInfo(peer) = ConnectInfo::<SocketAddr>::from_request_parts(parts, state)
            .await
            .map_err(IntoResponse::into_response)?;
        let proxy = parts.extensions.get::<TrustedAuthProxy>().map(|p| p.0);
        resolve_client_ip(peer.ip(), proxy, &parts.headers)
            .map(Self)
            .ok_or_else(|| {
                (
                    StatusCode::BAD_REQUEST,
                    [(header::CACHE_CONTROL, "no-store")],
                    Json(ErrorResponse {
                        error: ErrorData {
                            code: "INVALID_REQUEST",
                            message_key: "auth.invalid_client_address",
                            details: [],
                        },
                        request_id: Uuid::new_v4().to_string(),
                    }),
                )
                    .into_response()
            })
    }
}

fn resolve_client_ip(peer: IpAddr, proxy: Option<IpAddr>, headers: &HeaderMap) -> Option<IpAddr> {
    let peer = peer.to_canonical();
    if Some(peer) != proxy {
        return Some(peer);
    }
    let mut values = headers.get_all(&CLIENT_IP).iter();
    let forwarded = values
        .next()?
        .to_str()
        .ok()?
        .parse::<IpAddr>()
        .ok()?
        .to_canonical();
    if values.next().is_some() || forwarded.is_unspecified() || forwarded.is_multicast() {
        return None;
    }
    Some(forwarded)
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    const EDGE: IpAddr = IpAddr::V4(std::net::Ipv4Addr::LOCALHOST);
    const DIRECT: IpAddr = IpAddr::V4(std::net::Ipv4Addr::new(192, 0, 2, 3));
    const FORWARDED: IpAddr = IpAddr::V4(std::net::Ipv4Addr::new(198, 51, 100, 3));

    #[test]
    fn forwarding_headers_do_not_change_an_untrusted_peer_address() {
        let mut headers = HeaderMap::new();
        headers.insert(&CLIENT_IP, HeaderValue::from_static("198.51.100.3"));
        assert_eq!(resolve_client_ip(DIRECT, None, &headers), Some(DIRECT));
        assert_eq!(
            resolve_client_ip(DIRECT, Some(EDGE), &headers),
            Some(DIRECT)
        );
    }

    #[test]
    fn a_trusted_proxy_supplies_a_single_canonical_client_address() {
        let mapped_edge = "::ffff:127.0.0.1".parse().unwrap();
        let mut headers = HeaderMap::new();
        headers.insert(&CLIENT_IP, HeaderValue::from_static("::ffff:198.51.100.3"));
        assert_eq!(
            resolve_client_ip(mapped_edge, Some(EDGE), &headers),
            Some(FORWARDED)
        );
    }

    #[test]
    fn a_trusted_proxy_cannot_fall_back_to_a_shared_or_ambiguous_address() {
        let mut headers = HeaderMap::new();
        assert_eq!(resolve_client_ip(EDGE, Some(EDGE), &headers), None);
        for invalid in [
            "198.51.100.3, 192.0.2.3",
            "192.0.2.3:42000",
            "0.0.0.0",
            "ff02::1",
        ] {
            headers.insert(&CLIENT_IP, HeaderValue::from_static(invalid));
            assert_eq!(resolve_client_ip(EDGE, Some(EDGE), &headers), None);
        }
        headers.insert(&CLIENT_IP, HeaderValue::from_static("198.51.100.3"));
        headers.append(&CLIENT_IP, HeaderValue::from_static("192.0.2.3"));
        assert_eq!(resolve_client_ip(EDGE, Some(EDGE), &headers), None);
    }
}
