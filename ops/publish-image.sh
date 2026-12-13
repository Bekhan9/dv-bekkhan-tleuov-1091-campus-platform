#!/usr/bin/env bash
set -euo pipefail

account=$(aws sts get-caller-identity --query Account --output text)
registry="$account.dkr.ecr.$AWS_REGION.amazonaws.com"
image="$registry/$REPOSITORY"
lookup() {
  local output
  output=$(aws ecr batch-get-image --repository-name "$REPOSITORY" \
    --image-ids "imageTag=$1" --output json)
  jq -r --arg tag "$1" '
    if .images | length > 0 then .images[0].imageId.imageDigest
    elif (.failures | length == 1) and .failures[0].failureCode == "ImageNotFound" then ""
    else error("Could not resolve ECR tag " + $tag)
    end
  ' <<< "$output"
}

sha_digest=$(lookup "$IMAGE_SHA")
if [[ "$EVENT" == workflow_dispatch ]]; then
  [[ -n "$sha_digest" ]] || { echo 'The rollback SHA image is missing from ECR'; exit 1; }
  exit 0
fi
if [[ -z "$sha_digest" ]]; then
  aws ecr get-login-password | docker login --username AWS --password-stdin "$registry"
  docker build --platform linux/amd64 -t "$image:$IMAGE_SHA" .
  docker push "$image:$IMAGE_SHA"
  sha_digest=$(lookup "$IMAGE_SHA")
fi
if [[ "$RELEASE" != main ]]; then
  release_digest=$(lookup "$RELEASE")
  if [[ -z "$release_digest" ]]; then
    manifest=$(aws ecr batch-get-image --repository-name "$REPOSITORY" \
      --image-ids "imageDigest=$sha_digest" --query 'images[0].imageManifest' --output text)
    aws ecr put-image --repository-name "$REPOSITORY" --image-tag "$RELEASE" \
      --image-manifest "$manifest" --image-digest "$sha_digest" --query 'image.imageId'
  else
    [[ "$release_digest" == "$sha_digest" ]] || { echo 'Release tag points to a different digest'; exit 1; }
  fi
fi
