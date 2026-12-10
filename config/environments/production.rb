require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # The cache and the background jobs keep their tables in the primary database, beside the record (5a: one database,
  # one layout for every environment). solid_queue runs inside Puma (SOLID_QUEUE_IN_PUMA, config/puma.rb), one check
  # at a time (config/queue.yml), as development runs them.
  # The hosted demo (5b) writes nothing, its cache included: it keeps one in memory.
  config.cache_store = ENV["PROVENANCE_PIPELINE_DEMO"] == "1" ? :memory_store : :solid_cache_store
  config.active_job.queue_adapter = :solid_queue

  # The secret that signs the session and its forms' tokens: SECRET_KEY_BASE when set; otherwise a file made on the
  # first start and kept with the record (5a: in the data volume, so every process reads the same one, the MCP
  # server's through docker exec included, and an update keeps it). An image's build precompiles its assets with
  # SECRET_KEY_BASE_DUMMY set, and makes none.
  unless ENV["SECRET_KEY_BASE"].present? || ENV["SECRET_KEY_BASE_DUMMY"].present?
    config.secret_key_base = ProvenancePipeline::Application.secret_key_from(
      ENV.fetch("SECRET_KEY_BASE_FILE") { Rails.root.join("storage/secret_key_base") }
    )
  end

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Only the local address may reach the app (5a). It has no login, so a web page that points a name of its own at
  # 127.0.0.1 (DNS rebinding) is refused. ALLOWED_HOSTS adds names, comma-separated: the demo's, on its own server
  # (5b). The health check answers whatever the name.
  config.hosts = [ "localhost", IPAddr.new("127.0.0.1"), IPAddr.new("::1"),
                   *ENV.fetch("ALLOWED_HOSTS", "").split(",").map(&:strip).reject(&:empty?) ]
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  # Behind a proxy that ends HTTPS (the hosted demo's Caddy, 5b): its requests are taken as HTTPS, so the links and
  # redirects the app makes are. Never set for the release on a user's machine, which answers on plain HTTP.
  config.assume_ssl = ENV["PROVENANCE_PIPELINE_ASSUME_SSL"] == "1"
end
