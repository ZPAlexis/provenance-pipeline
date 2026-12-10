require "rails_helper"

# The release (5a): what its start script runs before the server, once per start.
RSpec.describe "release: commands" do
  let(:newest) { Rails.root.join("tmp/backups/stand-in.dump") }

  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("verifier:status")
    allow(Rake::Task["db:prepare"]).to receive(:invoke)
    allow(DatabaseBackup).to receive(:daily).and_return(newest)
  end

  # solid_queue outlives a stop: a check left running would block its role or company for an hour.
  it "says the checks left running were cut off by the last stop, and leaves queued and finished ones alone" do
    running = create(:check_run, status: "running", updated_at: 1.minute.ago)
    queued = create(:check_run, status: "queued")
    done = create(:check_run, status: "done")

    expect(run_task("release:start").out).to end_with("Checks cut off by the last stop: 1.\n")

    expect(running.reload).to have_attributes(status: "failed", error: CheckRun::CUT_OFF, active?: false)
    expect(running.finished_at).to be_present
    expect(queued.reload.status).to eq("queued") # still in solid_queue's table: it runs once the server starts
    expect(done.reload.status).to eq("done")
    expect(run_task("release:start").out).not_to include("cut off") # nothing left to say
  end

  it "backs the record up once a day before preparing it, and afresh before an update's migrations" do
    expect(run_task("release:start").out).to eq("The newest backup: #{newest}\n")
    expect(DatabaseBackup).to have_received(:daily)
    expect(Rake::Task["db:prepare"]).to have_received(:invoke)

    migrations = ActiveRecord::Base.connection_pool.migration_context
    allow(migrations).to receive(:needs_migration?).and_return(true)
    allow(ActiveRecord::Base.connection_pool).to receive(:migration_context).and_return(migrations)
    expect(run_task("release:start").out).to start_with("Before the update, backed up to #{newest}")
    expect(DatabaseBackup).to have_received(:call).once
  end

  # 5b: the hosted demo starts as its reader, which may write nothing: its record is its seed's to make.
  it "leaves the demo's record to its seed: no backup, no preparing, no checks cut off" do
    running = create(:check_run, status: "running", updated_at: 1.minute.ago)

    out = with_env(Demo::SETTING => "1") { run_task("release:start").out }

    expect(out).to eq("The demo: its record is made by its seed (bin/rails demo:seed), never at its start.\n")
    expect(DatabaseBackup).not_to have_received(:daily)
    expect(Rake::Task["db:prepare"]).not_to have_received(:invoke)
    expect(running.reload.status).to eq("running")
  end

  it "has nothing to back up on a first start, and prepares the database" do
    allow(DatabaseBackup).to receive(:record_exists?).and_return(false)

    expect(run_task("release:start").out).to eq("")
    expect(DatabaseBackup).not_to have_received(:daily)
    expect(Rake::Task["db:prepare"]).to have_received(:invoke)
  end

  it "refuses to check the boot against a database not made for it, since it drops it after" do
    expect { ReleaseBootCheck.new(env: { "PROVENANCE_PIPELINE_DATABASE_NAME" => "provenance_pipeline_production" }) }
      .to raise_error(ReleaseBootCheck::Failed, /name it with boot_check/)
  end
end
