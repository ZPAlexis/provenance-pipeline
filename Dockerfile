# syntax=docker/dockerfile:1
# check=error=true

# Provenance Pipeline as it runs on someone's own machine (Stage 5a): the app (Puma, with solid_queue inside it), the
# verification worker with its locked environment and Chromium, and the MCP server, in one image, for Intel and AMD
# and for Apple Silicon. Its database is PostgreSQL 16 beside it: release/compose.yaml runs the two, and the record
# lives in a volume, never in the image. Built and published by .github/workflows/image.yml.
#
#   docker build -t provenance-pipeline:local .
#   IMAGE=provenance-pipeline:local bash release/check-image.sh

ARG RUBY_VERSION=3.4.13
FROM docker.io/library/ruby:${RUBY_VERSION}-slim-trixie AS base

WORKDIR /rails

# What runs at run time: Python 3.13 for the worker, libatomic for the Node driver Playwright runs, curl for the
# health check, and jemalloc. And PostgreSQL's client at 16, the server's own version, from PostgreSQL's repository:
# backups run pg_dump and restores pg_restore, and Debian 13's 17 restore sets a parameter 16 doesn't know.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y ca-certificates curl libatomic1 libjemalloc2 python3 && \
    install -d /usr/share/postgresql-common/pgdg && \
    curl -fsSL -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc https://www.postgresql.org/media/keys/ACCC4CF8.asc && \
    echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt trixie-pgdg main" \
      > /etc/apt/sources.list.d/pgdg.list && \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y postgresql-client-16 && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# uv runs the worker, on Debian's Python, never one it downloads.
COPY --from=ghcr.io/astral-sh/uv:0.12.20 /uv /usr/local/bin/uv

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so" \
    UV_PYTHON="/usr/bin/python3.13" \
    UV_PYTHON_DOWNLOADS="never" \
    UV_NO_CACHE="1" \
    PLAYWRIGHT_BROWSERS_PATH="/ms-playwright"

# Throw-away stage: what builds the gems and the worker's environment.
FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

COPY .ruby-version Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    # -j 1: parallel compilation trips a QEMU bug (rails/bootsnap#495)
    bundle exec bootsnap precompile -j 1 --gemfile

# The worker's locked environment without its development tools; the worker itself once its code is in.
COPY workers/verifier/pyproject.toml workers/verifier/uv.lock workers/verifier/README.md workers/verifier/.python-version workers/verifier/
RUN cd workers/verifier && UV_COMPILE_BYTECODE=1 uv sync --locked --no-dev --no-install-project

COPY . .
RUN (cd workers/verifier && UV_COMPILE_BYTECODE=1 uv sync --locked --no-dev) && \
    chmod +x bin/* && \
    mkdir -p log storage tmp/pids && \
    bundle exec bootsnap precompile -j 1 app/ lib/ && \
    SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# The image itself.
FROM base

# Whose it is: Start prunes, and Uninstall removes, the images that carry it, never another app's.
LABEL org.opencontainers.image.source="https://github.com/ZPAlexis/provenance-pipeline"

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash

COPY --chown=rails:rails --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --chown=rails:rails --from=build /rails /rails

# Chromium for the worker, and what it needs from Debian: the headless shell alone, which is what it launches.
RUN /rails/workers/verifier/.venv/bin/playwright install --with-deps --only-shell chromium && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    chmod -R a+rX "${PLAYWRIGHT_BROWSERS_PATH}" && \
    mkdir -p /backups && chown rails:rails /backups

USER 1000:1000

# The release's settings (5a): solid_queue inside Puma; the secret made on the first start and kept in the storage
# volume; the backups in the folder the user's machine maps in; the API key, optional, from the file mounted for the
# worker alone; the worker run as built, never synced again.
ENV SOLID_QUEUE_IN_PUMA="1" \
    SECRET_KEY_BASE_FILE="/rails/storage/secret_key_base" \
    PROVENANCE_PIPELINE_BACKUPS_DIR="/backups" \
    PROVENANCE_PIPELINE_API_KEY_FILE="/run/secrets/api_key" \
    UV_NO_SYNC="1" \
    UV_FROZEN="1"

# Before the server: the record backed up, prepared, and its cut-off checks said so (bin/rails release:start).
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

EXPOSE 3000
HEALTHCHECK --interval=5s --timeout=5s --start-period=180s --retries=3 CMD curl -fsS http://localhost:3000/up || exit 1
CMD ["./bin/rails", "server"]
