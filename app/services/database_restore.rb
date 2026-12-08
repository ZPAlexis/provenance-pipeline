# Restores the record from a backup (Stage 5a): the release's one command for it, run from the release's folder with
# the app stopped:
#
#   docker compose run --rm app bin/rails release:restore                 # the newest backup
#   docker compose run --rm app bin/rails release:restore FILE=<its name> # another
#
# The record as it is is backed up first, so a restore can itself be undone. The database is then made again, empty,
# and the backup restored into it whole: its schema, its rows, the audit log's trigger. The next start migrates it if
# it came from an earlier version.
class DatabaseRestore
  class Error < StandardError; end

  def self.call(file = nil, dir: DatabaseBackup::DIR, runner: ->(env, *command) { system(env, *command) },
                disconnect: -> { ActiveRecord::Base.connection_pool.disconnect! }, report: ->(line) { puts line })
    raise Error, "The demo isn't restored: its seed makes it again (bin/rails demo:seed)." if Demo.on?

    # Chosen before the record's own backup is made, which would be the newest.
    path = pick(file, dir)
    others = other_connections
    raise Error, "Stop Provenance Pipeline first: #{others} other connection(s) to its database are open." if others.positive?

    report.call("The record as it was, backed up first: #{DatabaseBackup.call(dir:, report:).basename}") if DatabaseBackup.record_exists?
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    database = config.fetch(:database)
    env = config[:password] ? { "PGPASSWORD" => config[:password].to_s } : {}
    server = [ *([ "--host", config[:host].to_s ] if config[:host]), *([ "--port", config[:port].to_s ] if config[:port]),
               *([ "--username", config[:username].to_s ] if config[:username]) ]

    disconnect.call # nothing of this process holds the database it drops
    runner.call(env, "dropdb", *server, "--if-exists", database) or raise Error, "The database couldn't be dropped; nothing was restored."
    runner.call(env, "createdb", *server, database) or raise Error, "The database couldn't be made again: restore again to retry."
    runner.call(env, "pg_restore", *server, "--no-owner", "--no-privileges", "--exit-on-error", "--dbname", database, path.to_s) or
      raise Error, "#{path.basename} couldn't be restored whole: restore again from another backup."
    report.call("Restored #{path.basename}. Start Provenance Pipeline to use it.")
    path
  end

  # The backup by its name, in the backups folder alone; or, none named, the newest of this database's.
  def self.pick(file, dir)
    if file.present?
      path = Pathname.new(dir).join(File.basename(file.to_s))
      raise Error, "No backup named #{File.basename(file.to_s)} in the backups folder." unless path.file?

      path
    else
      DatabaseBackup.dumps(dir).first&.last or raise Error, "There is no backup in the backups folder."
    end
  end

  # Anyone else using the database: the server, its jobs, the MCP server. A restore while they run would fail, or be
  # written over.
  def self.other_connections
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      connection.select_value("SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid()").to_i
    end
  end
end
