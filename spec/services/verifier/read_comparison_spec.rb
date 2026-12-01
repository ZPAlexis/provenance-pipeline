require "rails_helper"

# The AI assistant's reads beside the app's AI's latest read of the same page before it (4f step 6): roles both found,
# found by one alone, titles and the list's flags, and whether the page's text was the same at both.
RSpec.describe Verifier::ReadComparison do
  let!(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example") }
  let(:page) { company.careers_page_url }

  def listing(title, url = nil) = { "title" => title, "url" => url, "location" => nil, "work_mode" => "unknown" }

  def by_app_ai(at:, listings:, hash: "sha256:#{'a' * 64}", **attributes)
    create(:page_check, company: company, purpose: "verification", step: nil, url: page, read_via: "render+llm", checked_at: at,
                        listings: listings, content_hash: hash, **attributes)
  end

  def by_assistant(at:, listings:, hash: "sha256:#{'a' * 64}", **attributes)
    create(:page_check, company: company, purpose: "reading", step: nil, url: page, read_via: "assistant", checked_at: at,
                        listings_read_at: at, listings: listings, content_hash: hash, **attributes)
  end

  it "compares each read with the app's AI's latest before it: by link as matching keys it, else by title" do
    by_app_ai(at: 10.days.ago, listings: [ listing("Old Role", "https://acme.example/jobs/9") ])
    by_app_ai(at: 3.days.ago, listings: [ listing("RevOps Engineer", "https://acme.example/jobs/1"),
                                          listing("GTM Analyst", "https://acme.example/jobs/2"),
                                          listing("Office Manager") ], listings_incomplete: true)
    by_assistant(at: 1.hour.ago, listings: [ listing("RevOps Engineer", "https://acme.example/jobs/1?utm_source=board"),
                                             listing("Senior GTM Analyst", "https://acme.example/jobs/2"),
                                             listing("office  manager"), listing("Data Engineer", "https://acme.example/jobs/3") ])

    pair = described_class.pairs.sole

    expect(pair).to have_attributes(same_text: true, both: 3, only_earlier: 0, only_assistant: 1, titles_differ: 1,
                                    flags_differ: [ :listings_incomplete ], days_apart: 3)
    expect(described_class.totals([ pair ])).to have_attributes(pages: 1, both: 3, only_earlier: 0, only_assistant: 1, agreement: 0.75)
  end

  it "says when the page's text changed between the reads, and leaves out a read with nothing earlier to compare" do
    by_app_ai(at: 20.days.ago, listings: [ listing("RevOps Engineer", "https://acme.example/jobs/1") ])
    by_assistant(at: 1.hour.ago, hash: "sha256:#{'b' * 64}", listings: [])
    create(:page_check, company: create(:company, :resolved), purpose: "reading", read_via: "assistant", step: nil, checked_at: 1.hour.ago)

    pair = described_class.pairs.sole

    expect(pair).to have_attributes(same_text: false, both: 0, only_earlier: 1, only_assistant: 0, days_apart: 20)
    expect(described_class.pairs(since: Date.current + 1)).to be_empty
  end

  it "prints counts alone, split by the page's text, and no rate from too few pages", type: :task do
    expect(run_task("verifier:compare_reads").out).to start_with("No page your AI assistant read has an earlier read")

    by_app_ai(at: 3.days.ago, listings: [ listing("RevOps Engineer", "https://acme.example/jobs/1") ])
    by_assistant(at: 1.hour.ago, listings: [ listing("RevOps Engineer", "https://acme.example/jobs/1") ])
    out = run_task("verifier:compare_reads").out

    expect(out).to include("Pages your AI assistant read, each beside the app's AI's latest read of it before: 1.",
                           "The page's text the same at both (the reading alone): 1 page. Roles: 1 found by both, 0 by the app's AI alone, " \
                           "0 by your AI assistant alone; too few pages for a rate (1 of the 5 it needs).",
                           "The page's text changed between them (reading and the page's own changes): none.",
                           "#1   same text      1 both,   0 the app's AI alone,   0 your assistant alone, 3 days apart")
    expect(out).not_to include("Acme", "RevOps")
    expect(run_task("verifier:compare_reads", SINCE: "last week").aborted).to eq("SINCE is a day, as #{Date.current.iso8601}.")
  end
end
