require "rails_helper"

# The release (5a): what its start script runs before the server, once per start.
RSpec.describe "release: commands" do
  # solid_queue outlives a stop: a check left running would block its role or company for an hour.
  it "says the checks left running were cut off by the last stop, and leaves queued and finished ones alone" do
    running = create(:check_run, status: "running", updated_at: 1.minute.ago)
    queued = create(:check_run, status: "queued")
    done = create(:check_run, status: "done")

    expect(run_task("release:start").out).to eq("Checks cut off by the last stop: 1.\n")

    expect(running.reload).to have_attributes(status: "failed", error: CheckRun::CUT_OFF, active?: false)
    expect(running.finished_at).to be_present
    expect(queued.reload.status).to eq("queued") # still in solid_queue's table: it runs once the server starts
    expect(done.reload.status).to eq("done")
    expect(run_task("release:start").out).to eq("") # nothing left to say
  end

  it "refuses to check the boot against a database not made for it, since it drops it after" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("verifier:status")

    expect { ReleaseBootCheck.new(env: { "PROVENANCE_PIPELINE_DATABASE_NAME" => "provenance_pipeline_production" }) }
      .to raise_error(ReleaseBootCheck::Failed, /name it with boot_check/)
  end
end
