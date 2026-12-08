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
module Demo
  SETTING = "PROVENANCE_PIPELINE_DEMO".freeze
  # Left in the database the seed made (ar_internal_metadata): only a database carrying it is ever made again.
  MARK = "provenance_pipeline_demo".freeze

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
    builder.new(report:).build!
  end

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
