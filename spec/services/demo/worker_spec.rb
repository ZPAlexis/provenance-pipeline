require "rails_helper"

# The demo's stand-in for the Python worker (5b): it answers from the made-up World, fetching nothing, and what it
# answers meets the same result contract the real worker's results meet.
RSpec.describe Demo::Worker do
  let(:world) { Demo::World.company(:acme) }
  let(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example", careers_page_url: world[:careers]) }

  around do |example|
    Demo::World.today = Date.current
    example.run
  ensure
    Demo::World.today = nil
  end

  def answer(command, targets) = described_class.new("spec").run(targets, command: command).results

  it "finds a careers page as the World has it: found, only a candidate, or none" do
    found, candidate, none = answer("resolve", [
      { id: "1", domain: "acme.example" }, { id: "2", domain: "tailspin.example" }, { id: "3", domain: "wingtip.example" }
    ])

    expect(found).to include("outcome" => "resolved", "careers_page_url" => world[:careers], "confidence" => "high")
    expect(candidate).to include("outcome" => "candidate", "confidence" => "low")
    expect(none).to include("outcome" => "failed", "failure" => "not_found")
    [ found, candidate, none ].each { |result| expect(Verifier::ResultContract.resolution_errors(result)).to be_empty }
  end

  it "reads a company's list as listed today, and says which roles on record it lists" do
    listed = world[:roles].find { |role| role[:title] == "Senior Solutions Engineer, Latin America" }
    posting = create(:posting, company: company, role_title: listed[:title], job_url: Demo::World.role_url(world, listed))
    gone = create(:posting, company: company, role_title: "Never listed here")
    result = answer("verify", [ Verifier::Targets.verify(company) ]).sole

    expect(Verifier::ResultContract.verification_errors(result)).to be_empty
    expect(result.dig("checks", 0, "method")).to eq("ats_api:greenhouse") # its board, read free
    verdicts = result["verdicts"].index_by { |verdict| verdict["posting_id"] }
    expect(verdicts[posting.id]).to include("verdict" => "verified_live", "method" => "link")
    expect(verdicts[gone.id]).to include("verdict" => "not_found")
  end

  it "leaves a page only the AI could read unread in a free check, and reads it, at a cost, otherwise" do
    contoso = Demo::World.company(:contoso)
    record = create(:company, :resolved, name: "Contoso", domain: "contoso.example", careers_page_url: contoso[:careers])

    paid = described_class.new("spec").run([ Verifier::Targets.verify(record) ], command: "verify").results.sole
    free = described_class.new("spec", free: true).run([ Verifier::Targets.verify(record) ], command: "verify").results.sole

    expect(paid.dig("checks", 0, "llm", "cost_usd")).to be > 0
    expect(free).to include("outcome" => "error", "reason" => Verifier::PagesToRead::NEEDS_READING, "verdicts" => [])
  end

  it "reads a role's description and weighs its fit within the contract" do
    role = world[:roles].first
    posting = create(:posting, company: company, role_title: role[:title], job_url: Demo::World.role_url(world, role))
    description = answer("describe", [ { id: posting.id, url: posting.job_url } ]).sole
    fit = answer("fit", [ { id: posting.id, resume: Demo::World::RESUME, background: [] } ]).sole

    expect(Verifier::ResultContract.description_errors(description)).to be_empty
    expect(description["text"]).to include("#{role[:title]} at Acme", "(required)")
    expect(Verifier::ResultContract.fit_score_errors(fit)).to be_empty
    expect(fit).to include("score" => role[:fit][:score])
    expect(fit["matches"].flat_map { |match| match["lines"] }).to all(include("line", "text"))
  end

  it "reuses a page's read within 14 days while it lists the same roles, as the real worker does, and reads it again otherwise" do
    contoso = Demo::World.company(:contoso)
    record = create(:company, :resolved, name: "Contoso", domain: "contoso.example", careers_page_url: contoso[:careers])
    listed = contoso[:roles].select { |role| Demo::World.listed?(role) }.map { |role| { "title" => role[:title], "url" => Demo::World.role_url(contoso, role) } }
    read = ->(ago, listings) { { page_check_id: "read-1", url: contoso[:careers], listings: listings, listing_count: listings.size, content_hash: "sha256:#{'0' * 64}", listings_read_at: ago.ago.utc.iso8601 } }
    check = ->(previous) { described_class.new("spec", free: true).run([ Verifier::Targets.verify(record).merge(previous: [ previous ]) ], command: "verify").results.sole }

    fresh = check.call(read.call(3.days, listed))
    expect(Verifier::ResultContract.verification_errors(fresh)).to be_empty
    expect(fresh.dig("checks", 0)).to include("method" => "reused", "reused_from" => "read-1")
    expect(check.call(read.call(15.days, listed))).to include("reason" => Verifier::PagesToRead::NEEDS_READING) # too old
    expect(check.call(read.call(3.days, listed.first(1)))).to include("reason" => Verifier::PagesToRead::NEEDS_READING) # its roles changed
  end

  it "opens a careers page for the AI assistant to read: its roles in its text, each with its own link" do
    contoso = Demo::World.company(:contoso)
    record = create(:company, :resolved, name: "Contoso", domain: "contoso.example", careers_page_url: contoso[:careers])
    page = answer("read", [ { id: record.id, url: contoso[:careers], label: "Contoso" } ]).sole

    expect(Verifier::ResultContract.render_errors(page)).to be_empty
    listed = contoso[:roles].select { |role| Demo::World.listed?(role) }
    expect(page["text"]).to include(*listed.pluck(:title))
    expect(page["links"].map(&:last)).to include(*listed.map { |role| Demo::World.role_url(contoso, role) })
  end

  it "writes the in-app drafter's letter and review within the contract: lines of the resume, the background's flagged" do
    title = "Senior Solutions Engineer, Latin America"
    letter = answer("draft", [ { id: "app-1", kind: "cover_letter", company: "Acme", role_title: title, resume: Demo::World::RESUME } ]).sole
    background = Background.new(Demo::World::BACKGROUND)
    not_on_resume = background.lines_of("not_on_resume").map { |number, line, part| { line: number, text: line, part: part } } +
                    [ { line: 40, text: Demo::World::LINKS.first[:text].lines[1].strip, part: Background::LINKS, source: "Pre-sales work" } ]
    review = answer("review", [ { id: "app-1", company: "Acme", role_title: title, resume: Demo::World::RESUME, not_on_resume: not_on_resume } ]).sole

    expect(Verifier::ResultContract.draft_errors(letter)).to be_empty
    expect(letter["drew_on"]).to all(include("line", "text", "used_for"))
    expect(letter.dig("llm", "model")).to eq(Demo::World::DRAFT_LLM) # as the worker's config has it: Opus 5.5 writes
    expect(Verifier::ResultContract.review_errors(review)).to be_empty
    flagged = (review["strengths"] + review["suggestions"]).flat_map { |item| item["background_lines"] }
    expect(flagged.pluck("part")).to include("not_on_resume", Background::LINKS)
    expect(answer("draft", [ { id: "app-2", kind: "outreach", company: "Acme", role_title: title, resume: Demo::World::RESUME } ]).sole)
      .to include("outcome" => "error") # none in the demo
  end

  it "revokes its run's credential as the operator would, mid-run, so the run's next write is refused" do
    Authority.run("agent:fit_scorer", scopes: %w[fit:write], purpose: "spec") do |credential|
      described_class.new("fit", revoke: "Asked for the wrong roles.").run([], command: "fit")

      expect(credential.reload.status).to eq("revoked")
      expect(credential.refusal).to include("revoked")
      revoked = AuditEvent.where(target_type: "AgentCredential", target_id: credential.id).sole
      expect(revoked).to have_attributes(actor: AuditEvent::OPERATOR, reasoning: include("Revoked by hand", "Asked for the wrong roles."))
    end
  end

  it "names its runs once each, under a folder of their own, and writes nothing" do
    first, second = 2.times.map { described_class.new("spec").run_dir }

    expect(first).not_to eq(second)
    expect(first.to_s).to include("tmp/demo-runs")
    expect(first).not_to exist
  end
end
