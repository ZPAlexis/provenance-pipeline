require "rails_helper"
require Rails.root.join("mcp/provenance_mcp")
ProvenanceMcp.tools
ProvenanceMcp.prompts

# Adding by link through MCP (4g step 2): the company, or the role and its company, added as the assistant on the
# operator's word; then, outside its credential, the free runs it asked for, in turn, and a role's description read at
# once; the answer says what was added and found, and hands over the fits. The runs and the read are stood in for here:
# the write path's own spec and the made-up run cover them. Save tools write, so examples may write after a call.
RSpec.describe "Adding by link, through MCP" do
  let(:asked) { [] }

  def call(tool, **arguments) = ProvenanceMcp::Tools.const_get(tool).call(**arguments, server_context: nil)

  def said(response) = response.content.sole[:text]

  # Each run ends as the verifier would end it, recorded in turn with who was acting.
  def stand_in_runs
    allow(CheckNowJob).to receive(:perform_now) do |run|
      asked << [ run.kind, run.board_read? ? "board" : run.request["after"], Current.principal ]
      run.update!(status: "done", started_at: Time.current, finished_at: Time.current, cost_usd: 0,
                  answer: ("verified_live" if run.kind == "role"),
                  summary: run.board_read? ? "Its board is its own: watched at #{run.company.careers_page_url}." : "Its own page is up and shows the role.")
    end
    allow(Verifier::Descriptions).to receive(:read!) do |postings, **|
      [ Verifier::Descriptions::Read.new(posting: postings.sole, outcome: "ok", summary: "read, 412 words through Greenhouse's job API.",
                                         version: nil, new_version: true) ]
    end
  end

  it "adds a role by its ATS link as the assistant, runs the board read then the check, reads its description, and hands over the fits" do
    profile = SearchProfile.create!(titles: [ "Sales Engineer" ], company_wants: "Revenue tools.")
    Resumes.keep!(profile, text: "Jordan Sample\nSales engineer.")
    stand_in_runs

    text = said(call(:AddByLink, what: "role", link: "https://job-boards.greenhouse.io/litware/jobs/4012", reason: "The operator wants it weighed.",
                                 found_at: "https://www.linkedin.com/jobs/view/4100123456"))

    company = Company.find_by!(name: "Litware")
    role = company.postings.sole
    expect(role).to have_attributes(tracking: "tracked", job_url: "https://job-boards.greenhouse.io/litware/jobs/4012")
    expect(AgentCredential.where(purpose: "mcp: add_by_link").sole).to have_attributes(actor: "agent:assistant", scopes: %w[watchlist:curate],
                                                                                         status: "revoked")
    expect(asked).to eq([ [ "company", "board", nil ], [ "role", "adding", nil ] ]) # in turn, outside the assistant's credential
    expect(Verifier::Descriptions).to have_received(:read!).with([ role ], purpose: "mcp: add_by_link, its description", issued_by: "agent:assistant")
    expect(text).to include("Recorded as yours, with the operator's reason.", "Litware added.", "at Litware: role id #{role.id}.",
                            "- Its board, read free: Its board is its own: watched at https://job-boards.greenhouse.io/litware.",
                            "- Checked free (#{role.role_title}): Still listed. Its own page is up and shows the role.",
                            "Its description: read, 412 words through Greenhouse's job API.",
                            "Weigh its fit when the operator asks: get_roles_to_weigh (role id #{role.id}), then save_fit_score: the ATS fit, " \
                            "its must-haves read one by one (no background is saved: the ATS fit alone).",
                            "Review the company when the operator asks: get_company_preferences, research it, save_company_review (company id #{company.id}).")
  end

  it "adds a company by its domain, asking for no run with no page, and says what can't be weighed" do
    stand_in_runs

    text = said(call(:AddByLink, what: "company", link: "contoso.example", reason: "Watch it."))

    company = Company.find_by!(domain: "contoso.example")
    expect(text).to include("Contoso added.", "Contoso: company id #{company.id}.",
                            "Its company review is skipped: no company preferences are saved")
    expect(text).not_to include("Checked free", "Weigh its fit")
    expect(asked).to be_empty
  end

  it "watches a careers page the operator gives, and reads its roles free" do
    stand_in_runs

    text = said(call(:AddByLink, what: "company", link: "fabrikam.example", page: "https://fabrikam.example/careers", reason: "Their page."))

    expect(Company.find_by!(domain: "fabrikam.example")).to have_attributes(resolution_status: "resolved", resolution_method: "manual")
    expect(asked.map(&:first)).to eq([ "company" ])
    expect(text).to include("Watched at https://fabrikam.example/careers, as given.", "- Checked free: Its own page is up")
  end

  it "says what it needs, and refuses an archived company unless told to track it again, saving nothing" do
    create(:company, :resolved, name: "Northwind", domain: "northwind.example", tracking: "dismissed")

    expect(said(call(:AddByLink, what: "thing", link: "x.example", reason: "x"))).to eq("Say what to add: a company or a role.")
    expect(said(call(:AddByLink, what: "company", link: "northwind.example", reason: "Back.")))
      .to start_with("Not saved: Northwind is archived: you declined it or let it go. Ask the operator")
    expect(said(call(:AddByLink, what: "role", link: "https://acme.example/careers/42", reason: "x")))
      .to start_with("Not saved: give its title, as its page shows it")
    expect(said(call(:AddByLink, what: "role", link: "https://www.linkedin.com/jobs/view/4100123456", title: "Sales Engineer", reason: "x")))
      .to include("a job board: its links are never read")
    expect(said(call(:AddByLink, what: "company", link: "acme.example", reason: " "))).to eq("Not saved: give the operator's reason: it goes on the record.")
    expect([ Company.where.not(name: "Northwind").count, CheckRun.count ]).to eq([ 0, 0 ])
  end

  it "says a role's fit can't be weighed with no resume saved" do
    stand_in_runs

    text = said(call(:AddByLink, what: "role", link: "https://acme.example/careers/42", title: "Sales Engineer", reason: "Fits."))

    expect(text).to include("Its fit can't be weighed: no resume is saved")
  end

  # 4g step 3: the prompt runs the whole flow, a role's or a company's, and asks for the reason when none is given.
  describe "the add_by_link prompt" do
    def prompt(**arguments) = ProvenanceMcp::Prompts::AddByLink.template(arguments).messages.sole.to_h.dig(:content, :text)

    it "adds a role and weighs it in full, or a company and reviews it, never a job board's page opened" do
      role = prompt(link: "https://job-boards.greenhouse.io/litware/jobs/4012", reason: "Strong fit.")
      company = prompt(link: "contoso.example", what: "company")

      expect(role).to start_with("Add this role, and its company with it, by its link, on my word: https://job-boards.greenhouse.io/litware/jobs/4012\nMy reason: Strong fit.")
      expect(role).to include("Call add_by_link (what: role)", "never open it: ask me for the employer's own page", "with track_again",
                              "get_roles_to_weigh (its id)", "the Background fit when my background is saved", "save_fit_score",
                              "save_company_review", "Separate\n   scores, never merged", "Nothing here spends API credit")
      expect(company).to include("Add this company by its link, on my word: contoso.example", "Ask me for my reason first",
                                 "Call add_by_link (what: company)", "save_company_review")
      expect(company).not_to include("get_roles_to_weigh")
      expect(prompt).to eq("Give the link: the role's own page or ATS posting, or the company's domain, careers page or ATS board.")
      expect(ProvenanceMcp::INSTRUCTIONS).to include("The add_by_link prompt runs it all")
    end
  end

  it "is a save tool, named in the server's instructions with what to say when asked to check all" do
    expect(ProvenanceMcp::Tools::AddByLink.ancestors).to include(ProvenanceMcp::SaveTool)
    expect(ProvenanceMcp::INSTRUCTIONS).to include("use add_by_link, only on their", "No tool starts a check of the companies on record",
                                                   "Check free on the", "offer the read_careers_pages prompt for the pages a free check leaves",
                                                   "check_company records nothing: it is no")
  end
end
