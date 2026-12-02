# Overlays a patched harbor_core binary on the official harbor-core image of
# the same release, so views, migrations, icons, entrypoint and base image stay
# exactly as upstream shipped them. Built by .github/workflows/build-patched-core.yml.
ARG UPSTREAM_TAG
FROM goharbor/harbor-core:${UPSTREAM_TAG}

ARG TARGETARCH
COPY --chown=harbor:harbor --chmod=0755 harbor_core-${TARGETARCH} /harbor/harbor_core
