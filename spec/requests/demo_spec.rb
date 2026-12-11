require "rails_helper"

# The hosted demo (5b step 2): look only. Every page reads, under its banner and out of search engines; every change
# and check is refused with one line before anything runs; and nothing is served while the app's database user could
# write, since the demo connects as its reader alone.
RSpec.describe "The hosted demo", type: :request do
  include ActiveJob::TestHelper

  around do |example|
    before = ENV.fetch(Demo::SETTING, nil)
    ENV[Demo::SETTING] = "1"
    example.run
  ensure
    before.nil? ? ENV.delete(Demo::SETTING) : ENV[Demo::SETTING] = before
  end

  # The test database's user may write; the demo's reader may not, as these read it.
  before { allow(Demo).to receive(:writable?).and_return(false) }

  let(:company) { create(:company, :resolved, name: "Acme", domain: "acme.example") }

  it "reads every page, under its banner, kept out of search engines" do
    role = create(:posting, company: company, role_title: "Solutions Engineer")
    [ root_path, applications_path, roles_path, role_path(role), companies_path, company_path(company), review_path,
      audit_path, profile_path, agents_path, about_path ].each do |path|
      get path

      expect(response).to have_http_status(:ok), path
      expect(response.body).to include(%(<div class="demo-banner" role="note">), "a made-up search, served look only",
                                       %(<meta name="robots" content="noindex, nofollow">))
      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
    end
  end

  it "says in its banner that it is the demo, where the project lives and how to run it, once on About (5b step 4)" do
    get about_path

    banner = "<strong>This is the demo:</strong> a made-up search, served look only, through a database user that can " \
             "only read."
    expect(response.body.scan(banner).size).to eq(1)
    links = Nokogiri::HTML(response.body).css(".demo-banner a")
    expect(links.map { |link| [ link.text, link["href"], link["target"], link["rel"] ] })
      .to eq([ [ "run it yourself", ProjectLinks::INSTALL_GUIDE, "_blank", "noopener" ],
               [ "Learn more about this project →", ProjectLinks::REPOSITORY, "_blank", "noopener" ] ])
    expect(response.body).to include("The app itself is local and single-user, with no login:")
    expect(response.body).not_to include("it answers on this computer alone")
    expect(Nokogiri::HTML(response.body).at_css(".about .made-by").text).to include("Made by ZPAlexis")
  end

  it "refuses every change and check with one line, before anything runs, and back where it was asked" do
    role = create(:posting, company: company, role_title: "Solutions Engineer", tracking: "suggested")
    credential, = AgentCredential.issue!(actor: "agent:verifier", scopes: %w[evidence:write], purpose: "spec", ttl: 1.hour,
                                         issued_by: AuditEvent::OPERATOR)
    asks = [
      -> { post companies_path, params: { link: "https://contoso.example", name: "Contoso", read: "1" } },
      -> { post check_runs_path, params: { company_id: company.id } },
      -> { post check_all_path },
      -> { patch track_role_path(role), params: { note: "Worth a look." } },
      -> { patch revoke_agent_credential_path(credential) },
      -> { patch profile_path, params: { search_profile: { titles: "Anything" } } }
    ]

    asks.each do |ask|
      expect { ask.call }.to not_change(Company, :count).and not_change(CheckRun, :count).and not_change(AuditEvent, :count)
        .and not_have_enqueued_job
      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(Demo::REFUSED)
    end
    expect(role.reload.tracking).to eq("suggested")
    expect(credential.reload.status).to eq("active")

    post companies_path, params: { link: "https://contoso.example" }, headers: { "Referer" => roles_url }
    expect(response).to redirect_to(roles_url)
  end

  it "serves nothing while its database user could write: it reads as its reader alone" do
    allow(Demo).to receive(:writable?).and_return(true)

    get root_path
    expect(response).to have_http_status(:service_unavailable)
    expect(response.body).to include("its database user could change its record", Demo::READER)

    get "/up" # Docker's health check still answers: the app is up, and says why it serves nothing
    expect(response).to have_http_status(:ok)
  end

  it "has no banner, refusal or noindex outside the demo" do
    ENV.delete(Demo::SETTING)

    get root_path
    expect(response.body).not_to include("demo-banner", "a made-up search", "noindex")
    expect(response.headers["X-Robots-Tag"]).to be_nil
    expect { post companies_path, params: { link: "https://contoso.example", name: "Contoso" } }.to change(Company, :count).by(1)
  end
end
