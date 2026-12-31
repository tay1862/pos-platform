"""Full configured API executable smoke on an already disposable database.

Invoked by CORE-04, using only the generated fixture role logins. No provider
request, real credentials, external network request or database changes.
"""
import base64
from contextlib import contextmanager
import json
from pathlib import Path
import selectors
import secrets
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


@contextmanager
def configured_process(executable, env, *, stdout, stderr, text=False, bufsize=-1, image=None):
    """Run a native binary or the exact local CI image; always clean up its own process."""
    name = None
    args = [str(executable)]
    child_env = env
    if image is not None:
        assert image in ("pos-api:smoke", "pos-worker:smoke")
        name = "pos-configured-smoke-" + secrets.token_hex(8)
        # Host networking is restricted to the dedicated Linux CI host and the
        # synthetic loopback PostgreSQL endpoint. Never expose a listener.
        args = ["docker", "run", "--pull", "never", "--rm", "--name", name, "--network", "host",
                "--read-only", "--cap-drop", "ALL", "--security-opt", "no-new-privileges"]
        for key in env:
            args += ["--env", key]
        args.append(image)
        child_env = {"PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", **env}
    process = None
    try:
        process = subprocess.Popen(args, env=child_env, stdout=stdout, stderr=stderr,
                                   text=text, bufsize=bufsize)
        yield process
    finally:
        try:
            if name is not None:
                subprocess.run(["docker", "rm", "-f", name], env=child_env,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                               timeout=10, check=False)
        finally:
            if process is not None:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait(timeout=5)
                if process.stdout is not None:
                    process.stdout.close()


def run_staging_process(api: Path, *, health_dsn, enrollment_dsn,
                        owner_dsn, device_dsn, runtime_dsn, image=None):
    # Inherit no environment credentials or HTTP proxy settings.
    env = {
        "POS_DEPLOYMENT_MODE": "staging",
        "POS_BIND_ADDR": "127.0.0.1:0",
        "DATABASE_URL": health_dsn,
        "POS_OWNER_ENROLLMENT_DATABASE_URL": enrollment_dsn,
        "POS_OWNER_AUTH_DATABASE_URL": owner_dsn,
        "POS_DEVICE_AUTH_DATABASE_URL": device_dsn,
        "POS_RUNTIME_DATABASE_URL": runtime_dsn,
        "POS_OWNER_HTTPS_ORIGIN": "https://pos.example.test",
        "POS_ENROLLMENT_SMTP_RELAY": "smtp.example.test",
        "POS_ENROLLMENT_SMTP_FROM": "qa@example.test",
        "POS_ENROLLMENT_SMTP_USERNAME": "qa@example.test",
        "POS_ENROLLMENT_SMTP_PASSWORD": secrets.token_hex(24),
        "POS_DEVICE_PIN_PEPPER": base64.urlsafe_b64encode(
            secrets.token_bytes(32)).decode().rstrip("="),
    }
    with tempfile.TemporaryFile() as stderr, configured_process(
        api, env, stdout=subprocess.PIPE, stderr=stderr,
        text=True, bufsize=1, image=image,
    ) as process:
        # The application chooses an unused port rather than reusing a
        # configured endpoint; consume only its fixed startup banner.
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ)
            address = None
            deadline = time.monotonic() + 20
            while time.monotonic() < deadline:
                ready = selector.select(max(0, deadline-time.monotonic()))
                if not ready:
                    break
                line = process.stdout.readline()
                if not line:
                    break
                if line.startswith("Listening on 127.0.0.1:"):
                    port = line.strip().rsplit(":", 1)[-1]
                    if port.isdigit() and 1 <= int(port) <= 65535:
                        address = f"http://127.0.0.1:{port}"
                        break
            if address is None:
                raise AssertionError("Configured staging process did not reach listener")
        # Force loopback-only requests even if CI environment has a proxy.
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        def request(path):
            try:
                with opener.open(address + path, timeout=5) as response:
                    return response.status, json.load(response)
            except urllib.error.HTTPError as error:
                with error:
                    return error.code, json.load(error)
        for path, status in (("/v1/health/live", "live"),
                             ("/v1/health/ready", "ready")):
            code, body = request(path)
            assert (code, body["data"]["status"]) == (200, status)
        # Basic route registration; protected screens correctly request
        # a normal session before use. No login or mail is attempted.
        for path in ("/v1/me", "/v1/modules", "/v1/catalog/snapshot"):
            code, body = request(path)
            assert code == 401 and "error" in body, path
        print("PASS configured staging API executable, five live role pools, "
              "loopback health and protected route registration", flush=True)



def run_worker_process(worker: Path, *, worker_dsn, scope, pending_count, image=None):
    """Confirm the configured worker completes existing synthetic outbox work."""
    initial = pending_count()
    if initial < 1:
        raise AssertionError("Worker fixture must contain pending notifications")
    env = {
        "POS_WORKER_DATABASE_URL": worker_dsn,
        "POS_OUTBOX_SCOPES": json.dumps([scope]),
    }
    with tempfile.TemporaryFile() as output, configured_process(
        worker, env, stdout=output, stderr=output, image=image,
    ) as process:
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if process.poll() is not None:
                raise AssertionError("Configured worker process ended prematurely")
            if pending_count() == 0:
                print("PASS configured worker executable drains synthetic "
                      "notification outbox for the configured store", flush=True)
                break
            time.sleep(0.25)
        else:
            raise AssertionError("Configured worker did not drain fixture outbox")
