"""Synthetic subprocess validation; never starts a provider or connects to a real DB."""
from pathlib import Path
import os
import subprocess

API = Path(__file__).resolve().parents[2] / "server" / "target" / "debug" / "pos-api"
BASE = {b"DATABASE_URL": b"postgresql://fixture:fixture@127.0.0.1:1/fixture",
        b"POS_DEPLOYMENT_MODE": b"development"}
MARKER = b"synthetic-media-secret"
MEDIA = {
    b"POS_MEDIA_S3_ENDPOINT": b"https://media.example.test",
    b"POS_MEDIA_S3_BUCKET": b"pos-media-fixture",
    b"POS_MEDIA_S3_REGION": b"us-east-1",
    b"POS_MEDIA_S3_ACCESS_KEY": b"synthetic-media-access",
    b"POS_MEDIA_S3_SECRET_KEY": MARKER,
}
PRODUCTION = {
    b"POS_DEPLOYMENT_MODE": b"production",
    **{name: BASE[b"DATABASE_URL"] for name in (
        b"POS_OWNER_ENROLLMENT_DATABASE_URL", b"POS_OWNER_AUTH_DATABASE_URL",
        b"POS_DEVICE_AUTH_DATABASE_URL", b"POS_RUNTIME_DATABASE_URL",
    )},
    b"POS_ENROLLMENT_SMTP_RELAY": b"smtp.example.test",
    b"POS_ENROLLMENT_SMTP_FROM": b"qa@example.test",
    b"POS_ENROLLMENT_SMTP_USERNAME": b"qa@example.test",
    b"POS_ENROLLMENT_SMTP_PASSWORD": b"synthetic-mail-credential",
}


def reject(case, extra, expected):
    # Supply only explicit fixture env, not inherited credentials/proxies.
    result = subprocess.run([os.fsencode(API)], env={**BASE, **extra},
                            capture_output=True, timeout=5)
    output = result.stdout + result.stderr
    if result.returncode == 0 or expected not in output or MARKER in output:
        raise AssertionError(f"{case}: expected redacted fail-closed startup")
    print(f"PASS {case}", flush=True)


if __name__ == "__main__":
    reject("partial development media configuration",
           {b"POS_MEDIA_S3_ENDPOINT": MEDIA[b"POS_MEDIA_S3_ENDPOINT"]},
           b"Private media storage configuration must be complete")
    reject("non-Unicode media secret rejected without disclosure",
           {**MEDIA, b"POS_MEDIA_S3_SECRET_KEY": b"\xff" + MARKER},
           b"POS_MEDIA_S3_SECRET_KEY")
    reject("invalid endpoint query redacted",
           {**MEDIA, b"POS_MEDIA_S3_ENDPOINT": b"https://media.example.test/?private=" + MARKER},
           b"Private media storage configuration is invalid")
    reject("production requires full media configuration", PRODUCTION,
           b"Private media storage configuration must be complete")
    reject("production rejects loopback override",
           {**PRODUCTION, **MEDIA, b"POS_MEDIA_ALLOW_LOOPBACK_HTTP": b"1"},
           b"Production media requires HTTPS")
