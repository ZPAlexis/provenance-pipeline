require "rails_helper"

# Adding by link as the operator's own AI assistant, on their word (4g step 1): Capture's write path under the assistant's
# credential (watchlist:curate), each write recorded as its own with the operator's reason, and the free runs it asks for
# (the read of the board its link is on, the check after adding) queued, then run in turn by the verifier.
RSpec.describe Verifier::AddByLink do
  include ActiveJob::TestHelper

  def as_assistant(&) = Authority.run("agent:assistant", scopes: %w[watchlist:curate], purpose: "mcp: add_by_link", &)

  def runs(added) = added.runs.map { |run| [ run.kind, run.request, run.requested_by, run.ceiling_usd.to_f ] }

  describe ".company!" do
    it "adds a company by its domain, tracked, as the assistant with the operator's reason, and asks for no run with no page" do
      added = as_assistant { described_class.company!("contoso.example", reason: "The operator wants to watch it.") }

      expect(added.company).to have_attributes(name: "Contoso", domain: "contoso.example", tracking: "tracked", resolution_status: nil)
      expect(added.runs).to be_empty
      event = AuditEvent.find_by!(target: added.company)
      expect(event).to have_attributes(actor: "agent:assistant", credential: have_attributes(scopes: %w[watchlist:curate]),
                                       reasoning: "Added by URL on the operator's word: https://contoso.example. The operator wants to watch it.")
    end

    it "watches a careers page the operator gives, on their word, and reads its roles free; never in place of one watched" do
      added = as_assistant { described_class.company!("fabrikam.example", page: "https://fabrikam.example/careers", reason: "Their own page.") }

      expect(added.company).to have_attributes(careers_page_url: "https://fabrikam.example/careers", resolution_status: "resolved",
                                               resolution_method: "manual", resolution_confidence: "confirmed")
      expect(added.company.audit_events.order(:occurred_at).last.reasoning).to eq("Set on the operator's word. Given when added.")
      expect(runs(added)).to eq([ [ "company", { "mode" => "free", "after" => "adding" }, "agent:assistant", 0.0 ] ])

      watched = create(:company, :resolved, name: "Litware", domain: "litware.example")
      again = as_assistant { described_class.company!("litware.example", page: "https://litware.example/jobs", reason: "Again.") }
      expect(again.note).to include("keeps its watched page, #{watched.careers_page_url}")
      expect(watched.reload.careers_page_url).to eq("https://litware.example/careers")
      expect(again.runs).to be_empty # nothing changed: no check asked for
    end

    it "adds a company by its ATS board, its board to try first, and asks for the free read that says whose it is" do
      added = as_assistant { described_class.company!("https://job-boards.greenhouse.io/woodgrove", reason: "Hiring in sales.") }

      expect(added.company).to have_attributes(name: "Woodgrove", careers_page_url: "https://job-boards.greenhouse.io/woodgrove",
                                               resolution_status: nil)
      expect(runs(added)).to eq([ [ "company", { "read" => "board" }, "agent:assistant", 0.0 ] ])
      expect(Verifier::BoardRead.link(added.company)).to eq("https://job-boards.greenhouse.io/woodgrove")
    end

    # Decision 5: one archived was declined or let go: tracked again only when the operator says so.
    it "tracks an archived company again only when told to, and a proposed one at once, its board read once" do
      archived = create(:company, :resolved, name: "Northwind", domain: "northwind.example", tracking: "dismissed")
      expect { as_assistant { described_class.company!("northwind.example", reason: "Back on.") } }
        .to raise_error(ArgumentError, /Northwind is archived: you declined it or let it go\. Ask the operator/)
      expect(archived.reload.tracking).to eq("dismissed")

      added = as_assistant { described_class.company!("northwind.example", reason: "They want it back.", track_again: true) }
      expect(added.company.reload.tracking).to eq("tracked")
      expect(added.note).to include("Northwind was archived: tracked again")

      proposal = create(:company, :proposed, name: "Tailspin", domain: "tailspin.example")
      chosen = nil
      expect { chosen = as_assistant { described_class.company!("tailspin.example", reason: "Chosen.") } }.not_to have_enqueued_job(CheckNowJob)
      expect(proposal.reload.tracking).to eq("tracked")
      expect(runs(chosen)).to eq([ [ "company", { "read" => "board" }, "agent:assistant", 0.0 ] ])
      expect(CheckRun.where(company: proposal).count).to eq(1) # the tracking's own read found this one queued
    end

    it "needs the operator's reason" do
      expect { as_assistant { described_class.company!("contoso.example", reason: " ") } }
        .to raise_error(ArgumentError, "give the operator's reason: it goes on the record")
      expect(Company.count).to eq(0)
    end
  end

  describe ".role!" do
    it "adds a role on its ATS board, its title read later, its company with it, and asks for the board read, then the check" do
      added = as_assistant do
        described_class.role!("https://job-boards.greenhouse.io/litware/jobs/4012", reason: "Strong fit.",
                              found_at: "https://www.linkedin.com/jobs/view/sales-engineer-4100123456")
      end

      expect(added.company).to have_attributes(name: "Litware", careers_page_url: "https://job-boards.greenhouse.io/litware", tracking: "tracked")
      expect(added.posting).to have_attributes(role_title: Posting::TITLE_PENDING, tracking: "tracked",
                                               job_url: "https://job-boards.greenhouse.io/litware/jobs/4012",
                                               posting_url: "https://www.linkedin.com/jobs/view/4100123456")
      expect(runs(added)).to eq([ [ "company", { "read" => "board" }, "agent:assistant", 0.0 ],
                                  [ "role", { "mode" => "free", "after" => "adding" }, "agent:assistant", 0.0 ] ])
      expect(AuditEvent.find_by!(target: added.posting).reasoning).to include("Added by URL on the operator's word: https://job-boards.greenhouse.io/litware/jobs/4012", "Strong fit.")
    end

    it "needs a role's title off an ATS board, and adds one on the company's own site with its check alone" do
      expect { as_assistant { described_class.role!("https://acme.example/careers/42", reason: "x") } }
        .to raise_error(ArgumentError, /give its title, as its page shows it/)
      expect(Company.count).to eq(0)

      added = as_assistant { described_class.role!("https://acme.example/careers/42", title: "Sales Engineer", reason: "Fits.") }
      expect(added.company).to have_attributes(name: "Acme", careers_page_url: nil, resolution_status: nil)
      expect(added.posting).to have_attributes(role_title: "Sales Engineer", tracking: "tracked")
      expect(runs(added)).to eq([ [ "role", { "mode" => "free", "after" => "adding" }, "agent:assistant", 0.0 ] ])
    end

    it "tracks an archived role again at a company tracked, as pasting it in the app does" do
      company = create(:company, :resolved, name: "Acme", domain: "acme.example")
      role = create(:posting, company: company, role_title: "Sales Engineer", tracking: "dismissed", job_url: "https://acme.example/careers/42")

      added = as_assistant { described_class.role!("https://acme.example/careers/42", title: "Sales Engineer", reason: "Back on.") }

      expect(added.posting).to eq(role)
      expect(role.reload.tracking).to eq("tracked")
      expect(added.note).to include("was archived: tracked again")
    end

    it "runs the board read before the check, outside the assistant's credential" do
      added = as_assistant { described_class.role!("https://job-boards.greenhouse.io/litware/jobs/4012", reason: "Fits.") }
      order = []
      allow(CheckNowJob).to receive(:perform_now) { |run| order << [ run.kind, Current.principal ] }

      described_class.run!(added)

      expect(order).to eq([ [ "company", nil ], [ "role", nil ] ])
    end
  end

  # The rules themselves (Authority), whatever the service does: what the assistant may and may not write of a company it
  # adds, and the only checks it may ask for.
  describe "the rules" do
    it "refuses a company created as a proposal or watched, a page or domain changed where there is one, a paid check, a nameless role off a board" do
      watched = create(:company, :resolved, name: "Acme", domain: "acme.example")
      as_agent("agent:assistant", scopes: %w[watchlist:curate]) do
        expect { Company.create!(name: "Fabrikam", tracking: "suggested", proposal: { "why" => "x" }) }.to raise_error(Authority::Denied)
        expect { Company.create!(name: "Fabrikam", careers_page_url: "https://fabrikam.example/careers", resolution_status: "resolved",
                                 resolution_method: "manual", resolution_confidence: "confirmed", resolved_at: Time.current) }.to raise_error(Authority::Denied)
        expect { watched.update!(careers_page_url: "https://acme.example/jobs") }.to raise_error(Authority::Denied)
        expect { Verifier::Candidates.set_page!(watched.reload, "https://acme.example/jobs", reasoning: "x", actor: "agent:assistant") }
          .to raise_error(Authority::Denied)
        expect { watched.reload.update!(domain: "acme.test") }.to raise_error(Authority::Denied)
        expect { CheckRun.create!(kind: "company", company: watched, requested_by: "agent:assistant", ceiling_usd: 0.05, request: { "mode" => "free", "after" => "adding" }) }
          .to raise_error(Authority::Denied)
        expect { CheckRun.create!(kind: "company", company: watched, requested_by: "agent:assistant", ceiling_usd: 0, request: {}) }
          .to raise_error(Authority::Denied)
        expect { watched.postings.create!(role_title: Posting::TITLE_PENDING, job_url: "https://acme.example/careers/7", tracking: "tracked") }
          .to raise_error(Authority::Denied)
      end
      expect(watched.reload).to have_attributes(careers_page_url: "https://acme.example/careers", domain: "acme.example")
      expect(Authority::HUMAN_ONLY).to include("Ask for a check that spends API credit")
    end
  end
end
