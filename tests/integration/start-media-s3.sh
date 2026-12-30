#!/usr/bin/env bash
# Disposable, private S3-compatible QA fixture only. Caller owns cleanup.
start_media_s3() {
  local name="$1"
  export AWS_ACCESS_KEY_ID="$(openssl rand -hex 16)"
  export AWS_SECRET_ACCESS_KEY="$(openssl rand -hex 24)"
  export AWS_DEFAULT_REGION=us-east-1 S3_BUCKET=pos-media-qa
  docker run --rm -d --name "$name" -p 127.0.0.1::8333 \
    -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e S3_BUCKET \
    chrislusf/seaweedfs:4.59
  docker inspect --format '{{.Image}}' "$name"
  docker image inspect chrislusf/seaweedfs:4.59 --format '{{index .RepoDigests 0}}'
  export POS_QA_MEDIA_ENDPOINT="http://127.0.0.1:$(docker port "$name" 8333/tcp | cut -d: -f2)"
  export POS_QA_MEDIA_BUCKET="$S3_BUCKET"
  export POS_QA_MEDIA_ACCESS_KEY="$AWS_ACCESS_KEY_ID"
  export POS_QA_MEDIA_SECRET_KEY="$AWS_SECRET_ACCESS_KEY"
  for _ in $(seq 1 60); do
    aws --endpoint-url "$POS_QA_MEDIA_ENDPOINT" s3api head-bucket --bucket "$S3_BUCKET" >/dev/null 2>&1 && break
    sleep 1
  done
  aws --endpoint-url "$POS_QA_MEDIA_ENDPOINT" s3api head-bucket --bucket "$S3_BUCKET"
}
