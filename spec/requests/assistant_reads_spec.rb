require "rails_helper"

# A check through the AI assistant, said on the record (4f step 5): a role's checks, a company's recent checks, every
# "By" cell under the agent that wrote, and the dashboard's runs say when a list came from a page the operator's own AI
# assistant read, or a run was asked for by it, and a page a free check left unread is said to wait for it.
RSpec.describe "A check through the AI assistant, on the pages", type: :request do
  let!(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example") }
  let!(:role) { create(:posting, company: company, role_title: "RevOps Engineer", tracking: "tracked") }
  let(:opened) { Time.utc(2026, 11, 30, 12) }
  let!(:read) do
    create(:page_check, company: company, purpose: "reading", step: nil, url: company.careers_page_url, read_via: "assistant",
                        listings_read_at: opened, checked_at: opened, run_id: "20261130T120000Z-read")
  end

  before do
    create(:page_check, company: company, purpose: "verification", step: nil, url: company.careers_page_url, read_via: "reused",
                        reused_from: read, listings_read_at: opened, checked_at: opened + 60, run_id: "20261130T120100Z-verify",
                        matches: [ { posting_id: role.id, verdict: "verified_live", reasoning: "Listed at its own link." } ])
    Authority.run("agent:verifier", scopes: %w[postings:verify evidence:write], purpose: "check now: Acme (free)", issued_by: "agent:assistant") do
      role.update!(verification_state: "verified_live", last_checked_at: opened + 60)
      AuditEvent.record_write!(role, actor: "agent:verifier",
                                     reasoning: "Listed at its own link. From a page your AI assistant read (opened 2026-11-30). Run 20261130T120100Z-verify.")
    end
    create(:check_run, company: company, requested_by: "agent:assistant", status: "done", ceiling_usd: 0, cost_usd: 0,
                       request: { "mode" => "free", "after" => "reading" }, summary: "2 roles read, the whole list.", finished_at: opened + 90)
  end

  it "says under a role's checks, and under who wrote its listing, that it came from a page your AI assistant read" do
    get role_path(role)

    expect(response.body).to include("from a page your AI assistant read (opened 2026-11-30)", "asked by your AI assistant, from a page it read",
                                     "A free check calls no AI", "read_careers_pages")
  end

  it "names your AI assistant's read among a company's recent checks, and a page left for it" do
    create(:page_check, company: company, purpose: "verification", step: nil, url: "#{company.careers_page_url}?page=2", outcome: "error",
                        reason: "needs_reading", read_via: "render", checked_at: opened + 120, run_id: "20261130T120200Z-verify")

    get company_path(company)

    expect(response.body).to include("your AI assistant&#39;s read", "read by your AI assistant", "from a page your AI assistant read",
                                     "left unread", "left for your AI assistant to read: a free check calls no AI")
    expect(response.body).not_to include("(needs_reading)")
  end

  it "says in the audit log who asked for a run, and on the dashboard which runs were free and why" do
    get audit_path
    expect(response.body).to include("asked by your AI assistant, from a page it read")

    get root_path(tab: "agents")
    expect(response.body).to include("(its careers page, free, after your AI assistant read it)")

    # 4g: a check after the assistant added a role by its link.
    role_run = create(:check_run, :role, company: company, requested_by: "agent:assistant", status: "done", ceiling_usd: 0, cost_usd: 0,
                                         request: { "mode" => "free", "after" => "adding" }, finished_at: opened + 100)
    get root_path(tab: "agents")
    expect(response.body).to include("at Acme (free, after your AI assistant added it)")
    expect(role_run.reload.free?).to be(true)
  end

  it "points from the pages left unread to the prompt that reads them" do
    create(:page_check, company: company, purpose: "verification", step: nil, url: company.careers_page_url, outcome: "error",
                        reason: "needs_reading", read_via: "render", checked_at: opened + 300, run_id: "20261130T120500Z-verify")

    get check_all_path

    expect(response.body).to include("1 page left unread by a free check", "Read the pages a free check left", "(read_careers_pages)")
  end
end
