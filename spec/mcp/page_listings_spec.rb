require "rails_helper"
require Rails.root.join("mcp/provenance_mcp")
ProvenanceMcp.tools

# What a careers page lists, as the operator's own AI assistant read it (4f step 4): checked against the page as the app
# opened it, saved as the assistant's under page_reads:write, then the free check it asks for, run by the verifier with no
# AI anywhere, records the verdicts from the read while the page still links to the roles saved. Save tools write.
RSpec.describe "What a careers page lists, through MCP" do
  let!(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example") }
  let!(:role) { create(:posting, company: company, role_title: "RevOps Engineer", tracking: "tracked") }
  let!(:unread) do
    create(:page_check, company: company, purpose: "verification", step: nil, url: company.careers_page_url, outcome: "error",
                        reason: "needs_reading", read_via: "render", run_id: "20261127T120000Z-verify", checked_at: 1.hour.ago)
  end
  let(:opened_at) { 10.minutes.ago.change(usec: 0) }
  let!(:render) do
    company.page_renders.create!(
      page_check: unread, run_id: "20261127T130000Z-read", url: company.careers_page_url, final_url: company.careers_page_url,
      http_status: 200, title: "Careers", text: "Open roles\nRevOps Engineer\nSolutions  Engineer\nNext page",
      links: [ [ "RevOps Engineer", "https://acme.example/jobs/1" ], [ "Solutions Engineer", "https://acme.example/jobs/2" ],
               [ "Next page", "https://acme.example/careers?page=2" ] ],
      content_hash: "sha256:#{'c' * 64}", rendered_at: opened_at
    )
  end
  let(:listings) do
    [ { title: "RevOps Engineer", link: 1, work_mode: "remote" }, { title: "Solutions Engineer", link: 2, location: "Lisbon" } ]
  end
  let(:asked) { [] }

  def call(tool, **arguments) = ProvenanceMcp::Tools.const_get(tool).call(**arguments, server_context: nil)

  def said(response) = response.content.sole[:text]

  def save(**overrides)
    call(:SavePageListings, page: unread.id, listings: listings, shows_job_listings: true, explicit_no_openings: false,
                            listings_incomplete: false, many_employers: false, single_job_posting: false,
                            notes: "Two roles, one page.", model: "claude-test-1", **overrides)
  end

  # The verifier's free check after the save: the page opened again, its role links the ones saved, so the earlier read
  # (the assistant's, among the targets' previous reads) is reused and matched, as the worker does. `changed` stands in
  # for a page that no longer links to them.
  def stand_in_worker(changed: false)
    worker = instance_double(Verifier::Worker, run_dir: Pathname.new("tmp/verifier/20261127T131000Z-verify"))
    allow(worker).to receive(:run) do |targets, command:|
      asked << [ targets, command ]
      target = targets.sole
      previous = target[:previous].find { |read| read[:url] == company.careers_page_url }
      check = { "url" => company.careers_page_url, "checked_at" => Time.current.utc.iso8601, "content_hash" => previous[:content_hash] }
      result =
        if changed
          { "outcome" => "error", "reason" => "needs_reading", "complete" => false, "verdicts" => [],
            "checks" => [ check.merge("outcome" => "error", "reason" => "needs_reading", "method" => "render") ] }
        else
          { "outcome" => "ok", "complete" => true, "listing_count" => 2,
            "verdicts" => [ { "posting_id" => role.id, "verdict" => "verified_live", "method" => "link", "reasoning" => "Listed at its own link.",
                              "listing" => { "title" => "RevOps Engineer", "url" => "https://acme.example/jobs/1" } } ],
            "checks" => [ check.merge("outcome" => "ok", "method" => "reused", "reused_from" => previous[:page_check_id],
                                      "listings" => previous[:listings], "listing_count" => 2, "listings_read_at" => previous[:listings_read_at]) ] }
        end
      Verifier::Worker::Run.new(dir: Pathname.new("tmp/verifier/20261127T131000Z-verify"), stopped: nil,
                                results: [ result.merge("kind" => "verification", "target_id" => company.id, "url" => company.careers_page_url) ])
    end
    allow(Verifier::Worker).to receive(:new).and_return(worker)
    allow(Verifier::Suggestions).to receive(:refresh!).and_return(Verifier::Suggestions::Refresh.new(created: 0, updated: 0, withdrawn: 0, run_id: nil, problems: []))
    allow(DatabaseBackup).to receive(:daily)
  end

  it "saves the read as the assistant's, checked against the page, and the free check it asks for records the verdict from it" do
    stand_in_worker

    text = said(save)

    read = company.page_checks.find_by!(purpose: "reading")
    expect(read).to have_attributes(read_via: "assistant", outcome: "ok", url: company.careers_page_url, listing_count: 2,
                                    content_hash: "sha256:#{'c' * 64}", run_id: "20261127T130000Z-read", reason: nil)
    expect([ read.listings_read_at, read.checked_at ]).to all(eq(opened_at))
    expect(read.listings).to eq([
      { "title" => "RevOps Engineer", "location" => nil, "url" => "https://acme.example/jobs/1", "work_mode" => "remote",
        "department" => nil, "employment_type" => "unknown" },
      { "title" => "Solutions Engineer", "location" => "Lisbon", "url" => "https://acme.example/jobs/2", "work_mode" => "unknown",
        "department" => nil, "employment_type" => "unknown" }
    ])
    expect(read.notes).to eq("Two roles, one page. Read by the operator's own AI assistant (claude-test-1, as it reports) from the page the app opened.")
    event = AuditEvent.find_by!(target: read)
    expect(event).to have_attributes(actor: "agent:assistant", credential: have_attributes(scopes: %w[page_reads:write]))
    expect(event.reasoning).to start_with("Read by the operator's AI assistant (claude-test-1, as it reports) from the page the app opened at")
    expect(event.changes_made.to_json).not_to include("Solutions Engineer") # the listings by their hash alone

    # The free check it asked for: no AI, the assistant's read among the earlier reads, the verdict the app's own matching's.
    run = CheckRun.sole
    expect(run).to have_attributes(kind: "company", requested_by: "agent:assistant", ceiling_usd: 0, status: "done",
                                   request: { "mode" => "free", "after" => "reading" })
    expect(Verifier::Worker).to have_received(:new).with(hash_including(free: true))
    expect(asked.sole.last).to eq("verify")
    expect(role.reload.verification_state).to eq("verified_live")
    verdict = AuditEvent.find_by!(target: role, action: "update")
    expect(verdict.reasoning).to include("Listed at its own link.", "From a page your AI assistant read (opened #{opened_at.utc.to_date}).")
    expect(verdict.credential).to have_attributes(actor: "agent:verifier", issued_by: "agent:assistant", purpose: "check now: Acme (free)")
    expect(company.page_checks.find_by!(purpose: "verification", read_via: "reused").reused_from).to eq(read)
    expect(Verifier::PagesToRead.list).to be_empty

    expect(text).to include("Saved 2 roles from Acme's page as yours, checked against the page.",
                            "The app's free check of Acme, after it (between markers, the record's text):", "<record>\n2 roles read, the whole list.")
    expect(text).not_to include("no verdict came from your read")
  end

  it "says when the page no longer links to the roles saved, and leaves it to read again" do
    stand_in_worker(changed: true)

    text = said(save)

    expect(text).to include("Its role links are no longer the ones you saved", "Open it again with read_careers_page",
                            "Still to read at this company: #{company.careers_page_url} (page id ")
    expect(role.reload.verification_state).to eq("pending")
    expect(company.page_checks.where(purpose: "reading").count).to eq(1) # the read stays, as evidence
  end

  it "saves nothing the page as opened doesn't bear out, and nothing from a page opened over a day ago" do
    expect(said(save(listings: [ { title: "RevOps Engineer", link: 9 } ]))).to eq("Not saved: no link of the page has the number 9 (it has 3).")
    expect(said(save(listings: [ { title: "Chief Vibes Officer", link: 1 } ]))).to eq('Not saved: not on the page as it was opened: "Chief Vibes Officer".')
    expect(said(save(next_page: 4))).to eq("Not saved: next_page is a link number the page has.")
    expect(said(save(listings: [ { title: "RevOps Engineer", work_mode: "sometimes" } ]))).to start_with("Not saved: work_mode is one of")
    expect(said(save(many_employers: true))).to start_with("Not saved: many_employers_kind is one of recruiter, job_board")
    expect(said(save(model: " "))).to eq("Not saved: give the model you are.")
    render.update_columns(rendered_at: 2.days.ago)
    expect(said(save)).to eq("Not saved: the page was opened more than a day ago: open it again (part 1) and read it anew.")
    expect(said(save(page: SecureRandom.uuid))).to start_with("No page opened by that id")

    expect([ PageCheck.where(purpose: "reading").count, CheckRun.count ]).to eq([ 0, 0 ])
  end

  it "keeps a title as the page shows it, whatever its case and spacing, and a page with no openings" do
    stand_in_worker

    said(save(listings: [ { title: "solutions engineer" } ], explicit_no_openings: false, next_page: 3, listings_incomplete: true))

    read = company.page_checks.find_by!(purpose: "reading")
    expect(read).to have_attributes(listing_count: 1, next_page_url: "https://acme.example/careers?page=2", listings_incomplete: true)
    expect(AuditEvent.find_by!(target: read).reasoning).to include("1 role, part of its list")
  end

  it "leaves the verdicts to the next check while one is under way" do
    create(:check_run, kind: "all", company: nil, status: "running", started_at: Time.current)

    text = said(save)

    expect(text).to eq("Saved 2 roles from Acme's page as yours, checked against the page.\n" \
                       "A check of Acme, or of all tracked companies, is under way: the next check uses your read.")
    expect(CheckRun.where(requested_by: "agent:assistant")).to be_empty
  end

  # The rule itself, whatever a tool does: the scope saves a reading and asks for a free check, nothing else.
  it "lets the scope save a read and ask for a free check, never a verification, a check that could spend, or a verdict" do
    as_agent("agent:assistant", scopes: %w[page_reads:write]) do
      expect { company.page_checks.create!(run_id: "x", purpose: "verification", url: company.careers_page_url, outcome: "ok", read_via: "assistant",
                                           checked_at: Time.current) }.to raise_error(Authority::Denied)
      expect { CheckRun.create!(kind: "company", company: company, requested_by: "agent:assistant", ceiling_usd: 0.05, request: {}) }
        .to raise_error(Authority::Denied)
      expect { role.update!(verification_state: "not_found", last_checked_at: Time.current) }.to raise_error(Authority::Denied)
    end
    expect(Authority::HUMAN_ONLY).to include("Ask for a check that spends API credit")
    expect(Authority::HUMAN_ONLY.join).not_to include("writes a verdict")
  end

  it "takes the work modes and employment types the worker's contract has" do
    contract = Rails.root.join("workers/verifier/src/verifier/contract.py").read
    literals = ->(name) { contract[/^#{name} = Literal\[(.*?)\]/, 1].scan(/"(\w+)"/).flatten }

    expect(ProvenanceMcp::Tools::SavePageListings::WORK_MODES).to eq(literals.call("WorkMode"))
    expect(ProvenanceMcp::Tools::SavePageListings::EMPLOYMENT_TYPES).to eq(literals.call("EmploymentType"))
    expect(Verifier::AssistantReads::EMPLOYMENT_TYPES).to eq(literals.call("EmploymentType"))
  end
end
