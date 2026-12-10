require "rails_helper"

# The demo (5b): its seed writes nothing unless the setting is on, the database's name says demo, and the database is
# new, empty, or one it made itself (decision 6). The operator's record and a release install's are never touched.
RSpec.describe Demo do
  def with_setting(value)
    before = ENV[Demo::SETTING]
    value.nil? ? ENV.delete(Demo::SETTING) : ENV[Demo::SETTING] = value
    yield
  ensure
    before.nil? ? ENV.delete(Demo::SETTING) : ENV[Demo::SETTING] = before
  end

  it "refuses with the setting off, and any database whose name doesn't say demo" do
    with_setting(nil) do
      expect(described_class.refusal("provenance_pipeline_demo")).to include("the demo setting is off")
    end
    with_setting("1") do
      expect(described_class.refusal("provenance_pipeline_development")).to include("isn't the demo's database")
      expect(described_class.refusal("provenance_pipeline")).to include("isn't the demo's database") # a release install's
      expect(described_class.refusal("provenance_pipeline_demo")).to be_nil
    end
  end

  it "seeds nothing at all into the test database, whose name isn't the demo's, even with the setting on" do
    create(:company, name: "Acme", domain: "acme.example")

    with_setting("1") do
      expect { described_class.seed!(report: ->(_) { }) }.to raise_error(Demo::Refused, /isn't the demo's database/)
    end
    expect(Company.pluck(:name)).to eq([ "Acme" ])
  end

  it "reads a database as empty, as holding a record, or as one it made, by its mark" do
    expect(described_class.database_state).to eq(:empty)

    create(:company)
    expect(described_class.database_state).to eq(:foreign)

    ActiveRecord::Base.connection_pool.internal_metadata[Demo::MARK] = "2026-12-08T12:00:00Z"
    expect(described_class.database_state).to eq(:marked)
  end

  # Decision 6: a database named for the demo but holding a record the seed didn't make is refused before any write.
  it "refuses a database holding a record it didn't make, and one in use, before writing anything" do
    allow(described_class).to receive(:refusal).and_return(nil)
    allow(described_class).to receive(:remake!)
    create(:company, name: "Acme", domain: "acme.example")

    with_setting("1") do
      expect { described_class.seed!(report: ->(_) { }) }.to raise_error(Demo::Refused, /a record the demo's seed didn't make/)

      allow(described_class).to receive(:database_state).and_return(:marked)
      allow(DatabaseRestore).to receive(:other_connections).and_return(2)
      expect { described_class.seed!(report: ->(_) { }) }.to raise_error(Demo::Refused, /stop the demo first/)
    end
    expect(described_class).not_to have_received(:remake!)
    expect(Company.count).to eq(1)
  end

  # Step 2: the served demo connects as its reader, the second guard behind the pages' refusal. (The test's own
  # transaction takes the role and its grants away again.)
  it "makes its reader a role that reads the record and can change nothing, and tells it from a user that could" do
    config = ActiveRecord::Base.connection_db_config
    connection = ActiveRecord::Base.connection
    create(:company, name: "Acme", domain: "acme.example")
    described_class.grant_reader!(config, role: "provenance_demo_reader_spec", password: "spec-only")

    expect(described_class.writable?(fresh: true)).to be(true) # the test's own user owns the tables
    connection.execute("SET ROLE provenance_demo_reader_spec")
    expect(described_class.writable?(fresh: true)).to be(false)
    expect(connection.select_value("SELECT count(*) FROM companies")).to eq(1)
    expect { connection.transaction(requires_new: true) { connection.execute("DELETE FROM companies") } }
      .to raise_error(ActiveRecord::StatementInvalid, /permission denied/)
    expect(connection.select_value("SELECT rolconfig::text FROM pg_roles WHERE rolname = current_user")).to include("default_transaction_read_only=on")
  ensure
    connection&.execute("RESET ROLE")
    described_class.writable?(fresh: true)
  end

  it "names no reader without its password, and never makes the seed's own user its reader" do
    config = ActiveRecord::Base.connection_db_config

    expect(described_class.grant_reader!(config, role: nil, password: nil)).to be_nil # none named: none made
    expect { described_class.grant_reader!(config, role: "provenance_demo_reader_spec", password: nil) }
      .to raise_error(Demo::Refused, /the reader's password too/)
    seed_user = config.configuration_hash[:username].presence # none where the test database is reached as the OS user
    next unless seed_user

    expect { described_class.grant_reader!(config, role: seed_user, password: "x") }.to raise_error(Demo::Refused, /never the seed's/)
  end

  it "never backs the demo up, nor restores it: its seed makes it again" do
    with_setting("1") do
      expect(DatabaseBackup.call(dir: Rails.root.join("tmp/backups"), runner: ->(*) { raise "pg_dump ran" })).to be_nil
      expect(DatabaseBackup.daily(dir: Rails.root.join("tmp/backups"))).to be_nil
      expect { DatabaseRestore.call }.to raise_error(DatabaseRestore::Error, /its seed makes it again/)
    end
  end
end
