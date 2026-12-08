require "rails_helper"

RSpec.describe CheckNowJob do
  let(:company) { create(:company, :resolved) }
  let(:run) { create(:check_run, :role, company: company) }
  let(:outcome) do
    Verifier::CheckNow::Outcome.new(answer: "not_found", summary: "None of the 12 roles on the page is it.",
                                     tally: { written: 1 }, cost_usd: 0.004, run_id: "20261007T120000Z-check")
  end

  before { allow(DatabaseBackup).to receive(:daily) }

  it "runs the check, backed up at most daily, and keeps what it found on the run" do
    allow(Verifier::CheckNow).to receive(:role).with(run.posting, issued_by: "human:operator", free: false).and_return(outcome)

    described_class.perform_now(run)

    expect(DatabaseBackup).to have_received(:daily)
    expect(run.reload).to have_attributes(status: "done", answer: "not_found", summary: /12 roles/,
                                          tally: { "written" => 1 }, cost_usd: 0.004, run_id: "20261007T120000Z-check")
    expect([ run.started_at, run.finished_at ]).to all(be_present)
  end

  # 5b: the demo's seed runs its checks through here, with a stand-in for the Python worker, its finder included.
  it "hands a worker it is given to the check, as its worker and its finder, and starts none of its own" do
    worker = Object.new
    allow(Verifier::CheckNow).to receive(:role).with(run.posting, issued_by: "human:operator", free: false, worker: worker, finder: worker)
                                               .and_return(outcome)

    described_class.perform_now(run, worker: worker)

    expect(run.reload.status).to eq("done")
  end

  # Review pass R5: the pages call it cut off without writing so; when its turn comes, it stays cut off.
  it "runs nothing for a run whose time ran out while it waited, and says so on its row" do
    run.update_columns(updated_at: 2.hours.ago)
    allow(Verifier::CheckNow).to receive(:role)

    described_class.perform_now(run)

    expect(Verifier::CheckNow).not_to have_received(:role)
    expect(run.reload).to have_attributes(status: "failed", error: CheckRun::CUT_OFF, started_at: nil, finished_at: be_present)
  end

  it "checks a company's whole careers page for a company run" do
    company_run = create(:check_run, company: company)
    allow(Verifier::CheckNow).to receive(:company).with(company, issued_by: "human:operator", free: false).and_return(outcome)

    described_class.perform_now(company_run)

    expect(company_run.reload.status).to eq("done")
  end

  # 4f: a run started with no API key set is a free check, and runs as one.
  it "runs a free check for a run started with no API key set" do
    without_api_key
    free_run = CheckRun.start_for!(company)
    allow(Verifier::CheckNow).to receive(:company).with(company, issued_by: "human:operator", free: true).and_return(outcome)

    described_class.perform_now(free_run)

    expect(free_run.reload).to have_attributes(status: "done", request: { "mode" => "free" }, ceiling_usd: 0)
  end

  it "checks everything for a run over everything, backed up in full by the check itself" do
    everything = create(:check_run, kind: "all", company: nil)
    allow(Verifier::CheckAll).to receive(:run!).with(everything)
      .and_return(Verifier::CheckAll::Outcome.new(summary: "137 companies read.", tally: { written: 3 }, cost_usd: 0.4,
                                                   run_id: "20261014T120000Z-verify"))

    described_class.perform_now(everything)

    expect(everything.reload).to have_attributes(status: "done", summary: "137 companies read.", cost_usd: 0.4)
    expect(DatabaseBackup).not_to have_received(:daily)
  end

  # 4e: a check that found a role's own posting moved its link there; what the page before said is read again from it.
  it "reads again the descriptions of the roles a check read whose own page moved, and says so after what it found" do
    allow(Verifier::CheckNow).to receive(:role).with(run.posting, issued_by: "human:operator", free: false).and_return(outcome)
    allow(Verifier::Descriptions).to receive(:reread_moved!)
      .and_return("One role's own page moved, so its description was read again from it (free): 1 another text.")

    described_class.perform_now(run)

    expect(Verifier::Descriptions).to have_received(:reread_moved!).with([ run.posting ], issued_by: "human:operator")
    expect(run.reload).to have_attributes(status: "done", summary: "None of the 12 roles on the page is it. One role's own page moved, " \
                                                                   "so its description was read again from it (free): 1 another text.")

    company_run = create(:check_run, company: company)
    kept = create(:posting, company: company, tracking: "tracked")
    create(:posting, company: company, tracking: "dismissed")
    allow(Verifier::CheckNow).to receive(:company).and_return(outcome)
    allow(Verifier::Descriptions).to receive(:reread_moved!).and_raise(Verifier::Worker::Error, "the description worker exited with status 1")

    described_class.perform_now(company_run)

    expect(Verifier::Descriptions).to have_received(:reread_moved!).with(contain_exactly(run.posting, kept), issued_by: "human:operator")
    expect(company_run.reload).to have_attributes(status: "done", summary: end_with("were not read again (Error)."))
  end

  it "reads a role's description for a description run, free, and says what it found" do
    described = create(:check_run, kind: "describe", company: company, posting: create(:posting, company: company))
    read = Verifier::Descriptions::Read.new(posting: described.posting, outcome: "ok", summary: "Read: 480 words through Ashby's job API.",
                                            version: nil, new_version: true)
    allow(Verifier::Descriptions).to receive(:read!).and_return([ read ])

    described_class.perform_now(described)

    expect(described.reload).to have_attributes(status: "done", answer: "read", summary: /480 words/, cost_usd: 0)
  end

  # 4d step 3: the operator's own links, read free.
  it "reads the operator's links for a links run, free, and says what it found" do
    profile = SearchProfile.create!(titles: [ "Solutions Engineer" ])
    link = ProfileLinks.keep!(profile, [ { label: "Website", url: "https://jordan.example" } ]).sole
    links = create(:check_run, kind: "links", company: nil)
    link.read_outcome = "ok"
    allow(ProfileLinks).to receive(:read!).and_return(ProfileLinks::Read.new(links: [ link ], summary: "Website: 3 pages", run_id: "r1"))

    described_class.perform_now(links)

    expect(ProfileLinks).to have_received(:read!).with([ link ], issued_by: "human:operator")
    expect(links.reload).to have_attributes(status: "done", answer: "read", summary: "Website: 3 pages", cost_usd: 0, run_id: "r1")
  end

  it "writes a resume review for a review run, in the language asked, and keeps what it cost" do
    application = create(:application, posting: create(:posting, company: company))
    asked = create(:check_run, kind: "review", company: company, posting: application.posting, request: { "language" => "Portuguese" })
    written = ResumeReviews::Written.new(application: application, review: ResumeReview.new, summary: "Resume review in Portuguese: 3 strengths.",
                                         cost_usd: 0.056, run_id: "20261023T120000Z-review")
    allow(ResumeReviews).to receive(:write!).and_return(written)

    described_class.perform_now(asked)

    expect(ResumeReviews).to have_received(:write!).with(application, language: "Portuguese", issued_by: "human:operator")
    expect(asked.reload).to have_attributes(status: "done", answer: "reviewed", summary: /3 strengths/, cost_usd: 0.056)
  end

  it "weighs the fit of the roles a fit run names, reading the descriptions they lack first, and keeps what it cost" do
    described = create(:posting, company: company, role_title: "Sales Engineer", job_url: "https://acme.example/jobs/1")
    described.role_descriptions.create!(text: "Discovery.", content_hash: "h", read_via: "render", url: described.job_url, run_id: "r",
                                        first_read_at: 1.day.ago, last_read_at: 1.day.ago)
    unread = create(:posting, company: company, role_title: "SE II", job_url: "https://acme.example/jobs/2")
    asked = create(:check_run, kind: "fit", company: nil, request: { "posting_ids" => [ described.id, unread.id ] })
    weighed = FitScores::Weighed.new(scores: [ FitScore.new ], unweighed: [ [ unread, "no description on record" ] ],
                                     summary: "Weighed: 72 for Sales Engineer at Acme (1 match, 1 gap); 1 role not weighed.",
                                     cost_usd: 0.007, run_id: "20261026T120000Z-fit")
    allow(Verifier::Descriptions).to receive(:read!).and_return([])
    allow(FitScores).to receive(:weigh!).and_return(weighed)

    described_class.perform_now(asked)

    expect(Verifier::Descriptions).to have_received(:read!).with([ unread ], purpose: "fit: descriptions to weigh", issued_by: "human:operator")
    expect(FitScores).to have_received(:weigh!).with(contain_exactly(described, unread), issued_by: "human:operator")
    expect(asked.reload).to have_attributes(status: "done", answer: "weighed", cost_usd: 0.007, summary: /72 for Sales Engineer/,
                                            tally: { "weighed" => 1, "not weighed" => 1 })
  end

  it "writes a draft for a draft run, as it was asked, and keeps what it cost" do
    application = create(:application, posting: create(:posting, company: company))
    ana = Contacts.save!(company, { name: "Ana Lima", kind: "recruiter" })
    asked = create(:check_run, kind: "draft", company: company, posting: application.posting,
                               request: { "kind" => "outreach", "language" => "Portuguese", "guidance" => "Discovery.", "contact_id" => ana.id })
    written = Drafts::Written.new(application: application, draft: Draft.new, summary: "Outreach note in Portuguese: 96 words.",
                                  cost_usd: 0.061, run_id: "20261019T120000Z-draft")
    allow(Drafts).to receive(:write!).and_return(written)

    described_class.perform_now(asked)

    expect(Drafts).to have_received(:write!).with(application, kind: "outreach", language: "Portuguese", guidance: "Discovery.",
                                                               contact: ana, issued_by: "human:operator")
    expect(asked.reload).to have_attributes(status: "done", answer: "drafted", summary: /96 words/, cost_usd: 0.061,
                                            run_id: "20261019T120000Z-draft")
  end

  it "fails with why when the check stopped or broke, so the page never waits forever" do
    stopped = outcome.dup.tap { |o| o.stopped = "API credit exhausted"; o.summary = "Stopped before a result: API credit exhausted." }
    allow(Verifier::CheckNow).to receive(:role).and_return(stopped)
    described_class.perform_now(run)
    expect(run.reload).to have_attributes(status: "failed", error: /API credit exhausted/)

    broken = create(:check_run, :role, company: company)
    allow(Verifier::CheckNow).to receive(:role).and_raise(Verifier::Worker::Error, "the verification worker exited with status 1")
    described_class.perform_now(broken)
    expect(broken.reload).to have_attributes(status: "failed", error: "Error: the verification worker exited with status 1")
  end

  it "leaves a run that is no longer queued alone" do
    run.update!(status: "done")
    allow(Verifier::CheckNow).to receive(:role)

    described_class.perform_now(run)

    expect(Verifier::CheckNow).not_to have_received(:role)
  end
end
