# Pinned: upstream Docker publishes are flaky (v3.8.50 never landed on Docker
# Hub) and Dependabot skips :latest, so a float silently rots. Verify the tag
# exists at https://hub.docker.com/r/diegosouzapw/omniroute/tags and boots
# before bumping.
#
# 3.8.52 (#16823) fixed ollama-cloud model discovery: 3.8.51 parsed
# /v1/models as `data.models || data.data`, but Ollama's response carries
# BOTH — `data` (OpenAI-style rows with `id`) and `models` (native rows with
# `slug`/`display_name` and no `id`). The parser took `data.models` first and
# every row was dropped for having no id/model/name, so discovery returned an
# empty catalog. With `synced_models_at` stamped by that empty sync, the
# 3.8.51 authoritative-live-catalog gate rejected every ollama-cloud model
# ("not available in the active live catalog"). 3.8.52 points discovery at
# https://ollama.com/api/tags and maps name/model -> id.
FROM diegosouzapw/omniroute:3.8.55@sha256:b0cd40ffb2e86e392191585ee06674bf9cbe51b92069b273b00395e75c04ab4d

# Adaptive heap sizing (verified 2026-10-04 via cgroup-limit podman runs):
# - upstream bakes OMNIROUTE_MEMORY_MB=1024 with a matching
#   NODE_OPTIONS=--max-old-space-size=1024, regardless of the service's real
#   memory cap
# - measured idle RSS: 514MB on 3.8.50, 361MB on 3.8.51. A 0.5GB service cap
#   leaves ~40MB of headroom on 3.8.50 before the first dashboard render, so
#   any allocation spike crosses the cgroup limit -> OOM-kill -> restart ->
#   healthcheck FAIL. That is the dominant template failure mode.
# - entrypoint derives heap from the container's cgroup memory limit (60%)
#   with a 448MB floor, so Hobby/Pro services use their full allowance — an
#   explicitly-passed OMNIROUTE_MEMORY_MB (e.g. via the template form) wins.
#   Blank the upstream-baked value first so the entrypoint can tell the
#   difference between baked and user-provided. NODE_OPTIONS must be blanked
#   too: it pins --max-old-space-size=1024, and with it left in place
#   run-standalone.mjs logs "heap limit conflict" on every boot (measured) and
#   the effective heap depends on flag-append order rather than the value the
#   entrypoint actually computed for the service's memory limit.
ENV OMNIROUTE_MEMORY_MB=""
ENV NODE_OPTIONS=""

# Low-risk memory trim (measured 2026-12-14: idle RSS 508MB baseline):
# disable two background jobs whose absence users don't notice — periodic
# credential health checks and SQLite optimize passes. Deployer-set Railway
# variables override these image defaults, so either can be re-enabled by
# setting it to false/true respectively in the service variables.
ENV OMNIROUTE_DISABLE_CREDENTIAL_HEALTH_CHECK=true
ENV OMNIROUTE_SQLITE_OPTIMIZE_ENABLED=false
COPY --chmod=0755 railway-entrypoint.sh /usr/local/bin/railway-entrypoint.sh

# OmniRoute runs on port 20128 by default
EXPOSE 20128

# Entrypoint runs as root: Railway mounts volumes root-owned, and uid 1000
# cannot write them -> fatal EACCES on the SQLite dir. This matches the
# official upstream template behavior (equivalent of RAILWAY_RUN_UID=0). The
# entrypoint also derives the V8 heap from the cgroup limit. See
# railway-entrypoint.sh.
USER root
ENTRYPOINT ["/usr/local/bin/railway-entrypoint.sh"]
CMD ["node", "dev/run-standalone.mjs"]

# Healthcheck for Railway deployment
HEALTHCHECK --interval=30s --timeout=10s --start-period=15s --retries=3 \
  CMD ["node", "healthcheck.mjs"]