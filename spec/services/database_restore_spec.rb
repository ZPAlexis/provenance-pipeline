require "rails_helper"

# The release's restore (5a): a backup back into the record, the record as it was backed up first.
RSpec.describe DatabaseRestore do
  let(:dir) { Pathname.new(Dir.mktmpdir) }
  let(:commands) { [] }
  let(:lines) { [] }
  let(:runner) { ->(_env, *command) { commands << command } }
  let(:database) { ActiveRecord::Base.connection_db_config.database }

  after { FileUtils.remove_entry(dir) }

  before do
    allow(described_class).to receive(:other_connections).and_return(0)
    allow(DatabaseBackup).to receive(:call).and_return(dir.join("#{database}-20261204T120000Z.dump"))
  end

  def dump_at(stamp) = dir.join("#{database}-#{stamp}.dump").tap { |path| FileUtils.touch(path) }
  def restore(file = nil) = described_class.call(file, dir:, runner:, disconnect: -> { }, report: ->(line) { lines << line })

  it "restores the newest backup into the database made again, the record as it was backed up first" do
    dump_at("20261201T120000Z")
    newest = dump_at("20261203T120000Z")

    expect(restore).to eq(newest)
    expect(DatabaseBackup).to have_received(:call)
    expect(commands.map(&:first)).to eq(%w[dropdb createdb pg_restore])
    expect(commands.first.last).to eq(database)
    expect(commands.last).to include("--no-owner", "--exit-on-error", "--dbname", database, newest.to_s)
    expect(lines).to eq([ "The record as it was, backed up first: #{database}-20261204T120000Z.dump",
                          "Restored #{newest.basename}. Start Provenance Pipeline to use it." ])
  end

  it "restores the backup named, from the backups folder alone" do
    older = dump_at("20261201T120000Z")
    dump_at("20261203T120000Z")

    expect(restore("../elsewhere/#{older.basename}")).to eq(older)
    expect { restore("nothing.dump") }.to raise_error(DatabaseRestore::Error, /No backup named nothing.dump/)
  end

  it "refuses with no backup, or while anything else holds the database, before writing anything" do
    expect { restore }.to raise_error(DatabaseRestore::Error, /no backup/)

    dump_at("20261203T120000Z")
    allow(described_class).to receive(:other_connections).and_return(2)
    expect { restore }.to raise_error(DatabaseRestore::Error, /Stop Provenance Pipeline first/)
    expect(commands).to be_empty
    expect(DatabaseBackup).not_to have_received(:call)
  end

  it "stops at the first step that fails, and says what is left" do
    dump_at("20261203T120000Z")
    failing = ->(_env, *command) { commands << command && command.first != "pg_restore" }

    expect { described_class.call(nil, dir:, runner: failing, disconnect: -> { }, report: ->(_) { }) }
      .to raise_error(DatabaseRestore::Error, /couldn't be restored whole/)
    expect(commands.map(&:first)).to eq(%w[dropdb createdb pg_restore])
  end
end
