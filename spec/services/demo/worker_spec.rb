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

  it "names its runs once each, under a folder of their own, and writes nothing" do
    first, second = 2.times.map { described_class.new("spec").run_dir }

    expect(first).not_to eq(second)
    expect(first.to_s).to include("tmp/demo-runs")
    expect(first).not_to exist
  end
end
