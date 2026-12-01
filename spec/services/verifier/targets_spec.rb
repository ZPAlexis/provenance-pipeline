require "rails_helper"

RSpec.describe Verifier::Targets do
  let(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example") }
  let(:page) { company.careers_page_url }

  def read(url: page, at: 2.days.ago, **attributes)
    create(:page_check, company: company, purpose: "verification", step: nil, url: url, checked_at: at, **attributes)
  end

  def adopt_board(confirmed_at: 1.day.ago)
    company.update!(board_vendor: "greenhouse", board_token: "acme", board_overlap: 0.98,
                    board_evidence: "greenhouse/acme lists 98% of the roles.", board_confirmed_at: confirmed_at)
  end

  describe ".verify" do
    it "sends the watched page, its postings, and the latest read of each page to reuse" do
      posting = create(:posting, company: company, role_title: "RevOps Engineer")
      read(at: 5.days.ago, content_hash: "sha256:old")
      latest = read(at: 2.days.ago, content_hash: "sha256:new", next_page_url: "#{page}?page=2")
      second = read(url: "#{page}?page=2", at: 2.days.ago)

      target = described_class.verify(company)

      expect(target).to include(id: company.id, url: page, board: nil,
                                postings: [ { id: posting.id, title: "RevOps Engineer", location: nil, url: nil, title_from_page: false } ])
      expect(target[:previous].pluck(:page_check_id)).to contain_exactly(latest.id, second.id)
      expect(target[:previous].find { |r| r[:page_check_id] == latest.id })
        .to include(content_hash: "sha256:new", next_page_url: "#{page}?page=2", listings: latest.listings)
    end

    it "sends only reads whose listings the LLM read, or that reused such a read" do
      read(read_via: "ats_api:greenhouse")
      read(outcome: "inaccessible", read_via: nil, listing_count: nil)
      reused = read(read_via: "reused", listings_read_at: 10.days.ago, at: 1.day.ago)

      previous = described_class.verify(company)[:previous]

      expect(previous.pluck(:page_check_id)).to eq([ reused.id ])
      # The 14-day valve runs on when the listings were last actually read, not on the reuse.
      expect(previous.first[:listings_read_at]).to eq(reused.listings_read_at.utc.iso8601)
    end

    # 4f: what the operator's own AI assistant read of a page is an earlier read to reuse, as the LLM's is; a page read so
    # leaves what the app's AI would cost there unknown ("about", never "at most $0").
    it "sends the AI assistant's read of a page to reuse, and knows no cost for a list it read" do
      by_assistant = read(purpose: "reading", read_via: "assistant", listings_read_at: 1.hour.ago, at: 1.hour.ago)

      expect(described_class.verify(company)[:previous].pluck(:page_check_id)).to eq([ by_assistant.id ])

      read(read_via: "reused", reused_from: by_assistant, at: 30.minutes.ago, run_id: "20261127T130000Z-verify")
      expect(described_class.full_read_cost(company)).to be_nil
      expect(Verifier::CheckNow.known_cost?(company)).to be(false)
    end

    # Found 2026-11-30: rows from before 4f may name a reuse as what they reused; its page then cost nothing here.
    it "costs a reuse of a reuse at the read that listed the roles" do
      origin = read(at: 6.days.ago)
      create(:llm_call, page_check: origin, cost_usd: 0.03)
      first = read(read_via: "reused", reused_from: origin, at: 4.days.ago, run_id: "20261126T120000Z-verify")
      read(read_via: "reused", reused_from: first, at: 2.days.ago, run_id: "20261128T120000Z-verify")

      expect(described_class.full_read_cost(company)).to be_within(1e-9).of(0.03)
      expect(company.page_checks.order(:checked_at).last.source_read).to eq(origin)
    end

    it "takes a read made before reuse existed as read when it was checked" do
      legacy = read(at: Time.utc(2026, 10, 1, 12))

      expect(described_class.verify(company)[:previous].first[:listings_read_at]).to eq(legacy.checked_at.utc.iso8601)
    end

    it "sends the company's board while its finding is fresh, and none after" do
      adopt_board
      expect(described_class.verify(company)[:board]).to eq(vendor: "greenhouse", board: "acme")

      company.update!(board_confirmed_at: 31.days.ago)
      expect(described_class.verify(company)[:board]).to be_nil
    end
  end

  describe ".board" do
    it "sends the distinct roles every page of the latest LLM read showed, and a role link to look behind" do
      read(at: 9.days.ago, run_id: "old", listings: [ { "title" => "Gone Role" } ])
      read(run_id: "latest", listings: [ { "title" => "Account Executive" },
                                         { "title" => "Data Engineer", "url" => "https://acme.example/jobs/2" } ])
      read(url: "#{page}?page=2", run_id: "latest", listings: [ { "title" => "Data Engineer" }, { "title" => "Recruiter" } ])

      expect(described_class.board(company)).to eq(
        id: company.id, name: "Acme", domain: "acme.example", titles: [ "Account Executive", "Data Engineer", "Recruiter" ],
        job_urls: [ "https://acme.example/jobs/2" ]
      )
    end

    it "skips a company whose page is read through an ATS API, free already" do
      read(read_via: "ats_api:lever")

      expect(described_class.board(company)).to be_nil
    end

    it "skips a company whose board was confirmed after its latest read, and looks again once the page is read since" do
      read(at: 2.days.ago)
      adopt_board(confirmed_at: 1.day.ago)
      expect(described_class.board(company)).to be_nil

      read(at: 1.hour.ago)
      expect(described_class.board(company)).to include(id: company.id)
    end

    it "skips a company never verified" do
      expect(described_class.board(company)).to be_nil
    end
  end

  describe ".full_read_cost" do
    it "is what every page of the latest verification cost, a reused page at what the read it reused cost" do
      first = read(at: 3.days.ago, run_id: "earlier")
      create(:llm_call, page_check: first, cost_usd: 0.03)
      read(run_id: "latest", read_via: "reused", reused_from: first)
      second = read(url: "#{page}?page=2", run_id: "latest")
      create(:llm_call, page_check: second, cost_usd: 0.02)
      create(:llm_call, page_check: second, purpose: "match", cost_usd: 0.001) # matching is not reading

      expect(described_class.full_read_cost(company)).to be_within(1e-9).of(0.05)
    end

    it "is nothing for a page read through an ATS API, and nil for a company never verified" do
      expect(described_class.full_read_cost(company)).to be_nil

      read(read_via: "ats_api:lever")
      expect(described_class.full_read_cost(company)).to eq(0.0)
    end
  end
  describe "postings sent" do
    it "never sends a dismissed posting, and sends each one's own page when known" do
      tracked = create(:posting, company: company, role_title: "RevOps Engineer", job_url: "https://acme.example/jobs/1")
      create(:posting, company: company, role_title: "Designer", tracking: "dismissed")

      expect(described_class.verify(company)[:postings])
        .to eq([ { id: tracked.id, title: "RevOps Engineer", location: nil, url: "https://acme.example/jobs/1", title_from_page: false } ])
    end

    it "asks the worker to name a role added without a title from its own page" do
      create(:posting, company: company, role_title: Posting::TITLE_PENDING, job_url: "https://acme.example/jobs/2")

      expect(described_class.verify(company)[:postings].sole).to include(title_from_page: true)
    end

    it "checks one role alone, with its company's watched page" do
      role = create(:posting, company: company, role_title: "RevOps Engineer")
      create(:posting, company: company, role_title: "Designer")

      target = described_class.check(role)

      expect(target).to include(id: company.id, url: page)
      expect(target[:postings].pluck(:id)).to eq([ role.id ])
    end
  end

  describe ".suggest" do
    let(:profile) { SearchProfile.new(titles: [ "Solutions Engineer" ]) }

    def role(title) = { "title" => title, "url" => "#{page}/#{title.parameterize}" }

    it "sends the roles every page of the latest read of the watched page listed, and the profile" do
      read(at: 5.days.ago, listings: [ role("Old Role") ])
      first = read(run_id: "run-2", at: 1.day.ago, listings: [ role("Solutions Engineer"), role("Designer") ])
      read(run_id: "run-2", url: "#{page}?page=2", at: 1.day.ago, listings: [ role("Designer"), role("Recruiter") ])

      target = described_class.suggest(company, profile)

      expect(target).to include(id: company.id, label: "Acme", page_check_id: first.id, profile: profile.to_worker)
      expect(target[:listings].pluck("title")).to eq([ "Solutions Engineer", "Designer", "Recruiter" ])
    end

    it "sends every role of the company on record, dismissed ones too: none is suggested anew" do
      read(listings: [ role("Solutions Engineer") ])
      tracked = create(:posting, company: company, role_title: "Designer", job_url: "#{page}/designer")
      dismissed = create(:posting, company: company, role_title: "Recruiter", location: "Remote", tracking: "dismissed")

      expect(described_class.suggest(company, profile)[:postings]).to contain_exactly(
        { id: tracked.id, title: "Designer", location: nil, url: "#{page}/designer" },
        { id: dismissed.id, title: "Recruiter", location: "Remote", url: nil }
      )
    end

    # A check of one role reads its own page first, and may settle there, or on another board it links to.
    it "skips a role's own page and any check that never read the watched page" do
      list = read(run_id: "run-1", at: 3.days.ago, listings: [ role("Solutions Engineer") ])
      read(run_id: "run-2", url: "https://boards.example/acme/jobs/1", at: 1.day.ago, listings: [ role("Other") ])
      create(:page_check, company: company, run_id: "run-3", purpose: "verification", step: nil,
                          url: "https://acme.example/jobs/9", checked_at: 1.hour.ago, listings: [])
      watched = create(:page_check, company: company, run_id: "run-3", purpose: "verification", step: nil,
                                    url: page, checked_at: 1.hour.ago, listings: [ role("Designer") ])

      expect(described_class.suggest(company, profile)).to include(page_check_id: watched.id, listings: [ role("Designer") ])

      watched.destroy!
      expect(described_class.suggest(company, profile)[:page_check_id]).to eq(list.id)
    end

    it "is nil when the watched page has not been read" do
      read(url: "https://acme.example/old-careers")

      expect(described_class.suggest(company, profile)).to be_nil
    end
  end
end
