# The release (Stage 5a): what its start script runs, and the check that production boots.
namespace :release do
  # The image's entrypoint runs it before the server, once per start (bin/docker-entrypoint).
  desc "As the release starts, before its server (5a): the record backed up and prepared, the checks the last stop cut off said so"
  task start: :environment do
    # The hosted demo (5b) is read as its reader alone: its record is made by its seed, never here.
    next puts("The demo: its record is made by its seed (bin/rails demo:seed), never at its start.") if Demo.on?

    # A backup of the record as it was, before anything changes it: once a day, and always before an update's
    # migrations. A first start has no record yet, and the demo's is made again by its seed, never backed up (5b).
    if DatabaseBackup.record_exists? && !Demo.on?
      updating = ActiveRecord::Base.connection_pool.migration_context.needs_migration?
      newest = updating ? DatabaseBackup.call : DatabaseBackup.daily
      puts "#{updating ? 'Before the update, backed up to' : 'The newest backup:'} #{newest}"
    end

    # Made on a first start, migrated after an update, as it is otherwise.
    Rake::Task["db:prepare"].invoke

    cut = CheckRun.cut_off_running!
    puts "Checks cut off by the last stop: #{cut}." if cut.positive?
  end

  # docs/install.md's restore: from the release's folder, with the app stopped,
  #   docker compose run --rm app bin/rails release:restore [FILE=<a backup's name>]
  desc "Restore the record from a backup, the newest or FILE=its name, with the app stopped; the record as it was backed up first (5a)"
  task restore: :environment do
    DatabaseRestore.call(ENV["FILE"])
  rescue DatabaseRestore::Error => e
    abort e.message
  end

  # Production as the release runs it: an empty database of its own, the assets precompiled, Puma with solid_queue
  # inside it, and the MCP server, each checked to answer. CI's boot job runs it on every push, with the production
  # gems alone, and bin/ci locally, so production can't break unseen again. It boots nothing itself: each part runs
  # in a process of its own, as production starts it.
  desc "Boot the app as production runs it, against an empty database of its own, and check that it answers (5a)"
  task :boot_check do
    ReleaseBootCheck.new.run
  end
end

require "fileutils"
require "net/http"
require "open3"
require "pathname"
require "timeout"
require "tmpdir"

class ReleaseBootCheck
  ROOT = File.expand_path("../..", __dir__)
  # Every page in the top bar (shared/_header_nav), on an empty record, and the audit log's Check results.
  PAGES = %w[/ /applications /roles /companies /review /audit /audit?view=checks /profile /agents /about].freeze
  # Handed to the MCP server too, which its client starts with a clean environment: where the database is, and how
  # Bundler finds the gems (CI installs the production ones alone).
  PASSED = /\A(PROVENANCE_PIPELINE_DATABASE_|BUNDLE_|GEM_|RUBY)/
  # A job through solid_queue, end to end: queued by this process, run by the worker inside Puma. A run already done,
  # so the job returns at once (CheckNowJob runs only a queued one): nothing is fetched, written or backed up.
  JOB = <<~'RUBY'.freeze
    run = CheckRun.create!(kind: "links", status: "done", requested_by: AuditEvent::OPERATOR, ceiling_usd: 0, finished_at: Time.current)
    job = CheckNowJob.perform_later(run)
    deadline = 60.seconds.from_now
    # Uncached: the runner's script runs inside Rails' executor, whose query cache would keep the first answer.
    until SolidQueue::Job.uncached { SolidQueue::Job.find_by(active_job_id: job.job_id)&.finished_at }
      abort "The job wasn't run within a minute: is solid_queue running inside Puma?" if Time.current > deadline
      sleep 0.5
    end
    puts "run by solid_queue (#{SolidQueue::Process.where(kind: "Worker").count} worker)"
  RUBY

  class Failed < StandardError; end

  def initialize(env: ENV)
    @name = env.fetch("PROVENANCE_PIPELINE_DATABASE_NAME", "provenance_pipeline_boot_check")
    # Its database is dropped after: it must be one made for it, never a record.
    raise Failed, "Its database is dropped after: name it with boot_check (#{@name} isn't)" unless @name.include?("boot_check")

    @port = env.fetch("BOOT_CHECK_PORT", "3999")
    @dir = Pathname.new(Dir.mktmpdir("boot_check"))
    @secret = @dir.join("storage/secret_key_base")
    # Its backups (release:start backs up) in its own folder, never beside a record's or in their mirror.
    @env = env.to_h.select { |name, _| name.match?(PASSED) }.merge(
      "RAILS_ENV" => "production", "PROVENANCE_PIPELINE_DATABASE_NAME" => @name, "SECRET_KEY_BASE" => nil,
      "SECRET_KEY_BASE_FILE" => @secret.to_s, "SOLID_QUEUE_IN_PUMA" => "1", "RAILS_LOG_LEVEL" => "warn",
      "PROVENANCE_PIPELINE_BACKUPS_DIR" => @dir.join("backups").to_s
    )
  end

  def run
    secret = nil
    step("an empty database of its own") do
      rails("db:drop", "DISABLE_DATABASE_ENVIRONMENT_CHECK" => "1")
      rails("db:prepare")
      nil
    end
    # Never printed: what it is, only that it is right.
    step("its secret, made on the first start, for its owner alone") { (secret = made_secret) && "128 hex digits, mode 600" }
    step("its assets, precompiled") { rails("assets:precompile", "SECRET_KEY_BASE_DUMMY" => "1") && nil }
    step("the start, before the server") do
      rails("release:start")
      raise Failed, "release:start kept no backup" if @dir.glob("backups/*.dump").empty?

      "the record backed up first"
    end
    @server = start_server
    step("the health check") { wait_for_up }
    step("each page, on an empty record") { PAGES.each { |path| page(path) } && "#{PAGES.size} pages" }
    step("another name, refused") { refused }
    step("a job") { rails("runner", JOB).strip }
    step("the MCP server") { mcp }
    step("the same secret throughout") { (@secret.read == secret or raise Failed, "the secret changed") && nil }
    puts "Production boots."
  rescue StandardError => e
    puts "\nFailed: #{e.message}"
    puts "The server's last lines:\n#{@log.read.lines.last(40).join}" if @log&.exist?
    exit 1
  ensure
    stop_server
    rails("assets:clobber", "SECRET_KEY_BASE_DUMMY" => "1", quiet: true)
    rails("db:drop", "DISABLE_DATABASE_ENVIRONMENT_CHECK" => "1", quiet: true)
    FileUtils.rm_rf(@dir)
  end

  private

  # A step and how it went: what its block says, or "ok".
  def step(name)
    print "#{name}... "
    said = yield
    puts(said.is_a?(String) ? said : "ok")
  end

  def rails(*args, quiet: false, **extra)
    output, status = Open3.capture2e(@env.merge(extra), "bin/rails", *args, chdir: ROOT)
    return output if status.success? || quiet

    raise Failed, "bin/rails #{args.first} exited with #{status.exitstatus}:\n#{output}"
  end

  def made_secret
    raise Failed, "no secret at #{@secret}" unless @secret.exist?
    raise Failed, "its secret is readable by others" unless (@secret.stat.mode & 0o777) == 0o600

    secret = @secret.read
    raise Failed, "its secret isn't 128 hex digits" unless secret.match?(/\A\h{128}\z/)

    secret
  end

  def start_server
    @log = @dir.join("server.log")
    Process.spawn(@env, "bin/rails", "server", "-b", "127.0.0.1", "-p", @port,
                  chdir: ROOT, out: @log.to_s, err: @log.to_s, pgroup: true)
  end

  def stop_server
    return unless @server

    Process.kill("TERM", -@server)
    Timeout.timeout(30) { Process.wait(@server) }
  rescue Errno::ESRCH, Errno::ECHILD
    nil
  rescue Timeout::Error
    Process.kill("KILL", -@server)
  end

  def get(path, host: "localhost:#{@port}")
    Net::HTTP.start("127.0.0.1", @port, open_timeout: 5, read_timeout: 60) do |http|
      http.get(path, "Host" => host)
    end
  end

  def wait_for_up
    deadline = Time.now + 120
    loop do
      raise Failed, "the server stopped" if Process.wait(@server, Process::WNOHANG)

      response = begin
        get("/up")
      rescue SystemCallError, Net::OpenTimeout, EOFError
        nil
      end
      return "answers" if response&.code == "200"
      raise Failed, "/up didn't answer within two minutes" if Time.now > deadline

      sleep 0.5
    end
  end

  def page(path)
    response = get(path)
    return if response.code == "200" && response.body.include?("</html>")

    raise Failed, "#{path} answered #{response.code}"
  end

  def refused
    response = get("/", host: "rebound.example")
    raise Failed, "a page answered another name (#{response.code}): no DNS rebinding protection" unless response.code == "403"

    "403"
  end

  def mcp
    require "mcp"
    transport = MCP::Client::Stdio.new(command: "bundle", args: [ "exec", "ruby", File.join(ROOT, "mcp/server.rb") ],
                                       env: @env.compact, read_timeout: 120)
    client = MCP::Client.new(transport: transport)
    client.connect(mode: :modern)
    tools = client.tools.map(&:name)
    raise Failed, "the MCP server lists no add_by_link" unless tools.include?("add_by_link")

    # A read of the record, in production's database: none on record here.
    answer = client.call_tool(name: "get_company_status", arguments: { company: "no-such-company.example" })
    text = answer.dig("result", "content", 0, "text")
    raise Failed, "get_company_status answered #{text.inspect}" unless text == 'No company matches "no-such-company.example".'

    "#{tools.size} tools, #{client.prompts.size} prompts, the record read"
  ensure
    transport&.close
  end
end
