//! One-time invitation for an independently verified existing Owner account.
use pos_application::{
    authentication::{AuthError, OpaqueToken, Result},
    employees::normalize_name,
    owner_factors::OwnerFactors,
};
use serde::Serialize;
use uuid::Uuid;

use super::{PgOwnerAuth, unavailable};

#[derive(Serialize)]
pub struct AcceptedOwnerInvitation {
    pub tenant_id: Uuid,
    pub store_id: Uuid,
    pub membership_id: Uuid,
}

fn invitation_error(error: sqlx::Error) -> AuthError {
    match error.as_database_error().and_then(|e| e.code()).as_deref() {
        Some("42501") => AuthError::Forbidden,
        Some("22023") => AuthError::InvalidRequest,
        Some("23505") => AuthError::Conflict,
        Some("55000") => AuthError::RateLimited { retry_seconds: 900 },
        _ => unavailable(error),
    }
}

impl PgOwnerAuth {
    pub async fn issue_owner_invitation(
        &self,
        access: &str,
        email: &str,
        request: Uuid,
    ) -> Result<(Uuid, OpaqueToken)> {
        let email = OwnerFactors::email(email)?;
        let id = Uuid::new_v4();
        let token = OpaqueToken::generate()?;
        let (mut tx, _) = self.device_transaction(access, true).await?;
        sqlx::query("SELECT pos_private.issue_owner_invitation($1,$2,$3,$4)")
            .bind(id)
            .bind(email)
            .bind(token.hash().as_slice())
            .bind(request)
            .execute(tx.as_mut())
            .await
            .map_err(invitation_error)?;
        tx.commit().await.map_err(unavailable)?;
        Ok((id, token))
    }

    pub async fn accept_owner_invitation(
        &self,
        access: &str,
        code: &str,
        name: &str,
        request: Uuid,
    ) -> Result<AcceptedOwnerInvitation> {
        let digest = OpaqueToken::parse(code)?.hash();
        let name = normalize_name(name)?;
        let (mut tx, _) = self.device_transaction(access, true).await?;
        let (tenant_id,store_id,membership_id)=sqlx::query_as::<_,(Uuid,Uuid,Uuid)>(
            "SELECT tenant_id,store_id,membership_id FROM pos_private.accept_owner_invitation($1,$2,$3)")
            .bind(digest.as_slice()).bind(name).bind(request).fetch_one(tx.as_mut())
            .await.map_err(invitation_error)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(AcceptedOwnerInvitation {
            tenant_id,
            store_id,
            membership_id,
        })
    }

    pub async fn revoke_owner_invitation(
        &self,
        access: &str,
        id: Uuid,
        request: Uuid,
    ) -> Result<()> {
        if id.is_nil() {
            return Err(AuthError::InvalidRequest);
        }
        let (mut tx, _) = self.device_transaction(access, true).await?;
        sqlx::query("SELECT pos_private.revoke_owner_invitation($1,$2)")
            .bind(id)
            .bind(request)
            .execute(tx.as_mut())
            .await
            .map_err(invitation_error)?;
        tx.commit().await.map_err(unavailable)?;
        Ok(())
    }
}
