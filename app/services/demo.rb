# The demo (Stage 5b): a made-up job search to look at, in a database of its own, never anyone's record. Its seed
# (bin/rails demo:seed) writes nothing unless all three of these hold, and says why otherwise (decision 6):
#
#   - the demo setting is on (PROVENANCE_PIPELINE_DEMO=1), which the hosted demo's compose file alone sets;
#   - the database's name says demo (the hosted demo's is provenance_pipeline_demo; the operator's record and a release
#     install's never do);
#   - the database is new or empty, or carries the seed's own mark, left when it made it: a real record named "...demo"
#     by someone is refused too.
#
# The risk was never a record emptied (the audit log refuses deletion, in the database itself) but demo rows mixed
# into one, which could never be cleanly taken out: so it refuses before its first write. Seeding again (fresh dates)
# drops and makes again only that marked database.
#
# Served, the demo is look only (decision 2, step 2): every change and check refused with one line, and the app
# connected as the demo's reader, a database role that may read and nothing else, made and granted by each seed. The
# app isn't served at all while its database user could write.
module Demo
  SETTING = "PROVENANCE_PIPELINE_DEMO".freeze
  # Left in the database the seed made (ar_internal_metadata): only a database carrying it is ever made again.
  MARK = "provenance_pipeline_demo".freeze
  # The role the served demo connects as, and its password: named by the hosted demo's compose file, for the seed.
  READER = "PROVENANCE_PIPELINE_DEMO_READER".freeze
  READER_PASSWORD = "PROVENANCE_PIPELINE_DEMO_READER_PASSWORD".freeze
  # The one line every change and check is refused with (decision 2).
  REFUSED = "This is a demo: look around, nothing changes here.".freeze
  # Where a visitor learns to run the app themselves: the README's section (the banner and the About page link it).
  RUN_IT_YOURSELF = "https://github.com/ZPAlexis/provenance-pipeline#run-it-yourself".freeze

  class Refused < StandardError; end

  module_function

  # The demo setting: on only where the hosted demo's compose file sets it, and in a demo seed's own process.
  def on? = ENV[SETTING] == "1"

  # Makes the demo's record, after the guards: the database made again from the schema, marked, then the made-up
  # search written as each of its writers would write it. Returns what it made, in words.
  def seed!(builder: Builder, report: ->(line) { puts line })
    config = ActiveRecord::Base.connection_db_config
    why = refusal(config.database) and raise Refused, why

    state = database_state
    raise Refused, "#{config.database} holds a record the demo's seed didn't make: it is never written to" if state == :foreign
    if state != :missing && (others = DatabaseRestore.other_connections).positive?
      raise Refused, "stop the demo first: #{others} other connection(s) to #{config.database} are open"
    end

    remake!(config, state)
    # Nothing it starts runs in the background: each check runs here, from made-up pages, never the real worker.
    ActiveJob::Base.queue_adapter = ActiveJob::QueueAdapters::TestAdapter.new
    builder.new(report:).build!.tap { grant_reader!(config) }
  end

  # The demo's reader, when the compose file names one: made if missing (it logs in, and may make nothing), its password
  # kept as given, every transaction of its read-only, and SELECT on the record the seed just made, granted again on
  # each seed since each makes the database again. Run as the seed's own user, after a whole build.
  def grant_reader!(config, role: ENV[READER].presence, password: ENV[READER_PASSWORD].presence)
    return unless role
    raise Refused, "give the reader's password too (#{READER_PASSWORD})" unless password
    raise Refused, "the reader is a role of its own, never the seed's (#{role})" if role == config.configuration_hash[:username].to_s

    connection = ActiveRecord::Base.connection
    name = connection.quote_column_name(role)
    made = connection.select_value("SELECT 1 FROM pg_roles WHERE rolname = #{connection.quote(role)}")
    # Its password never reaches a log.
    quietly do
      connection.execute("#{made ? 'ALTER' : 'CREATE'} ROLE #{name} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION " \
                         "PASSWORD #{connection.quote(password)}")
    end
    connection.execute("ALTER ROLE #{name} SET default_transaction_read_only = on")
    connection.execute("GRANT CONNECT ON DATABASE #{connection.quote_table_name(config.database)} TO #{name}")
    connection.execute("GRANT USAGE ON SCHEMA public TO #{name}")
    connection.execute("GRANT SELECT ON ALL TABLES IN SCHEMA public TO #{name}")
  end

  # Whether the app's database user could change the record: any table it may insert into, update, delete from or empty
  # (as its owner may, or a superuser). The served demo connects as its reader, which may not: the second guard, behind
  # the pages' refusal. Asked once a process (`fresh` asks again).
  def writable?(fresh: false)
    @writable = nil if fresh
    return @writable unless @writable.nil?

    @writable = ActiveRecord::Base.connection.select_value(<<~SQL)
      SELECT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                     WHERE n.nspname = 'public' AND c.relkind = 'r'
                       AND has_table_privilege(c.oid, 'INSERT, UPDATE, DELETE, TRUNCATE'))
    SQL
  end

  def quietly(&block) = ActiveRecord::Base.logger ? ActiveRecord::Base.logger.silence(&block) : yield

  # Why the seed may not write here, or nil: the setting and the database's name. (Its state is read once connected.)
  def refusal(database)
    return "the demo setting is off: #{SETTING}=1 is set by the hosted demo's compose file alone" unless on?
    return "#{database} isn't the demo's database: its name doesn't say demo" unless database.to_s.include?("demo")

    nil
  end

  # :missing (no database yet), :empty (nothing was ever written: no tables, or no audit event and no company),
  # :marked (one the seed made), or :foreign (anything else, never written to).
  def database_state
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      next :empty unless connection.table_exists?("audit_events")
      next :marked if connection.table_exists?("ar_internal_metadata") && marked?
      next :empty if AuditEvent.none? && Company.none?

      :foreign
    end
  rescue ActiveRecord::NoDatabaseError
    :missing
  end

  def marked? = ActiveRecord::Base.connection_pool.internal_metadata[MARK].present?

  # The database dropped (unless there is none yet) and made again from the schema, then marked as the seed's.
  def remake!(config, state)
    tasks = ActiveRecord::Tasks::DatabaseTasks
    ActiveRecord::Base.connection_pool.disconnect!
    tasks.drop(config) unless state == :missing
    tasks.create(config)
    tasks.load_schema(config)
    ActiveRecord::Base.establish_connection(config)
    ActiveRecord::Base.connection_pool.internal_metadata[MARK] = Time.current.utc.iso8601
  end
end
