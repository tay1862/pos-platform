use std::{env, process::ExitCode, time::Duration};

use pos_worker::{NotificationWorker, StoreScope};

#[tokio::main(flavor = "current_thread")]
async fn main() -> ExitCode {
    let Ok(url) = env::var("POS_WORKER_DATABASE_URL") else {
        eprintln!("POS_WORKER_DATABASE_URL is required");
        return ExitCode::FAILURE;
    };
    let scopes = env::var("POS_OUTBOX_SCOPES")
        .ok()
        .and_then(|raw| serde_json::from_str::<Vec<StoreScope>>(&raw).ok());
    let Some(scopes) =
        scopes.filter(|scopes| !scopes.is_empty() && scopes.iter().all(|scope| scope.is_valid()))
    else {
        eprintln!("POS_OUTBOX_SCOPES must contain valid store scopes");
        return ExitCode::FAILURE;
    };
    let Ok(worker) = NotificationWorker::connect(&url).await else {
        eprintln!("Unable to start the scoped POS outbox worker");
        return ExitCode::FAILURE;
    };
    let poll_interval = Duration::from_millis(200);
    let mut retry = poll_interval;
    loop {
        let mut failed = false;
        for scope in &scopes {
            if worker.publish(*scope, 100).await.is_err() {
                failed = true;
            }
        }
        if failed {
            eprintln!("Outbox delivery temporarily unavailable; retrying pending records");
            tokio::time::sleep(retry).await;
            retry = (retry * 2).min(Duration::from_secs(10));
        } else {
            retry = poll_interval;
            tokio::time::sleep(poll_interval).await;
        }
    }
}
