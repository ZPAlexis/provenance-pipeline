module Demo
  # The demo's made-up job search (5b decision 1, "one whole search"): a Solutions Engineer in São Paulo, Brazil, and
  # the dozen companies they watch. Every company and employer is made up, on .example addresses, which never resolve:
  # nothing here is ever fetched. The stand-in worker (Demo::Worker) reads its pages from here, and the seed
  # (Demo::Builder) writes the search day by day through the app's own write paths.
  #
  # A role is listed on its company's page from `from` days ago until `to` days ago (nil: still listed). Its `fit` is
  # how the fit scorer or the AI assistant weighs it: a score, the resume lines behind each point (found by the words
  # given), what the resume doesn't show, and its must-haves, one of which a resume may not show (capped at 69).
  module World
    module_function

    PROFILE = {
      name: "Solutions Engineering, Latin America",
      titles: [ "Solutions Engineer", "Sales Engineer", "Solutions Consultant", "Pre-Sales Engineer", "Solutions Architect" ],
      excluded_words: [ "Intern" ],
      places: [ "Brazil", "Latin America" ],
      work_modes: %w[remote hybrid]
    }.freeze

    RESUME = <<~TEXT.freeze
      Senior Solutions Engineer, São Paulo, Brazil
      Portuguese (native), English (fluent), Spanish (conversational)
      Experience
      Senior Solutions Engineer, Trey Research (B2B analytics SaaS), 2022 to now
      Ran technical discovery and tailored demos for 40+ mid-market and enterprise deals a year across Latin America
      Built proof-of-concept integrations with REST APIs, webhooks and SSO (SAML, OIDC) for evaluating customers
      Partnered with account executives on deals from $50k to $400k ARR, raising the technical win rate by a third
      Built and kept the demo environment and its seed data, in Python and SQL
      Led security questionnaires and architecture reviews with customers' IT and security teams
      Solutions Engineer, Wide World Importers (logistics platform), 2019 to 2022
      Supported the sales team on RFPs and technical evaluations for logistics customers in Brazil and Mexico
      Ran onboarding workshops and handed accounts over to implementation and customer success
      Automated pre-sales reporting with SQL and Metabase dashboards
      Implementation Analyst, Adventure Works (ERP consultancy), 2016 to 2019
      Configured ERP modules and data migrations for manufacturing customers
      Trained customer teams and wrote implementation guides
      Skills
      Technical discovery, demos, proofs of concept, RFPs and security reviews
      REST APIs, webhooks, SSO (SAML, OIDC), Postman
      Python, SQL, Metabase, Salesforce, HubSpot
      Education
      B.Sc. Information Systems, Bellows College, 2015
    TEXT

    BACKGROUND = {
      "looking_for" => "A senior pre-sales role at a product company selling to technical buyers, where I own discovery " \
                       "and proofs of concept from first call to technical win, remote from São Paulo or hybrid there.",
      "role_preferences" => <<~TEXT.strip,
        Titles: Solutions Engineer, Sales Engineer, Solutions Consultant
        Seniority: senior; open to lead
        What I want the work to be: discovery, demos and proofs of concept for technical buyers
        Signals to look for: a Latin America territory, Portuguese and Spanish customers, an API-first product
        Weaker fits: implementation only after the sale, quota-carrying sales roles
        How and where: remote from Brazil, or hybrid in São Paulo
      TEXT
      "not_on_resume" => <<~TEXT.strip
        Languages and work authorization: Brazilian citizen; Portuguese native, English fluent, Spanish conversational
        What the resume compresses: at Trey Research I also ran partner enablement for three systems integrators
        Skill scope: Kubernetes and Terraform from proofs of concept, not as an operator
        Certifications: AWS Certified Cloud Practitioner, 2023
      TEXT
    }.freeze

    LINKS = [
      { label: "Portfolio", url: "https://portfolio.example/",
        title: "Pre-sales work", text: "Case studies from pre-sales work.\nA proof of concept that connected a CRM to a data " \
                                       "warehouse through webhooks, in two weeks, for a retail customer in Brazil.\nA demo " \
                                       "environment rebuilt as code, seeded with Python, reused by a team of six." },
      { label: "Demo projects", url: "https://demos.example/",
        title: "Demo projects", text: "Small projects built for demos.\nAn SSO sandbox with SAML and OIDC providers side by " \
                                      "side.\nA webhook relay with retries and a dashboard, written in Python." }
    ].freeze

    PREFERENCES = {
      company_wants: "Product companies selling to a technical buyer, with an API-first product and customers or a team in " \
                     "Latin America.",
      company_avoids: "Agencies, staffing firms, and companies where pre-sales means implementation after the sale.",
      company_stages: %w[series_b series_c_plus public],
      company_sizes: %w[51-200 201-500 501-1000],
      company_models: %w[b2b],
      company_industries: [ "Developer tools", "Data and analytics", "Fintech" ],
      company_excluded: [ "Gambling" ]
    }.freeze
    # A change to them a month in (a new industry): the reviews read before it go stale.
    PREFERENCES_LATER = { company_industries: [ "Developer tools", "Data and analytics", "Fintech", "Logistics" ] }.freeze

    # The models the worker calls, as its config.py has them: Haiku 4.5 by default, Opus 5.5 for drafts and reviews.
    LLM = "claude-haiku-4-5-20251001".freeze
    DRAFT_LLM = "claude-opus-5-5".freeze

    # How each company's careers page is found and read. `board`: an ATS's API, read free; otherwise its page is rendered
    # and read by the AI. `found`: how resolution finds it (resolved, a low-confidence candidate, or not found);
    # `blocked`: the site refuses to be read.
    COMPANIES = [
      { key: :acme, name: "Acme", domain: "acme.example", careers: "https://acme.example/careers",
        board: { "vendor" => "greenhouse", "board" => "acme" }, found: :resolved,
        about: "an API platform for payments in Latin America",
        roles: [
          { title: "Senior Solutions Engineer, Latin America", location: "Remote, Brazil", mode: "remote", from: 70,
            musts: [ "5+ years in a customer-facing technical role", "Hands-on with REST APIs", "Fluent Portuguese and English" ],
            fit: { score: 88, level: "senior", why: "Discovery, demos and API proofs of concept for Latin America, as the resume shows.",
                   matches: { "Technical discovery and demos across Latin America" => "technical discovery",
                              "API and SSO proofs of concept" => "proof-of-concept integrations" },
                   gaps: { "Payments domain" => "No payments product on the resume." },
                   background: 91, musts: %w[resume resume resume] } },
          { title: "Solutions Engineer, Enterprise", location: "São Paulo, Brazil", mode: "hybrid", from: 64,
            musts: [ "Enterprise security reviews", "Salesforce" ],
            fit: { score: 76, level: "senior", why: "Enterprise deals and security reviews fit; the role leans toward large banks.",
                   matches: { "Security reviews with customers' IT teams" => "security questionnaires",
                              "Salesforce" => "Salesforce, HubSpot" },
                   gaps: { "Banking customers" => "No bank among the customers named." }, background: 79, musts: %w[resume resume] } },
          { title: "Solutions Architect, Payments", location: "Remote, Latin America", mode: "remote", from: 40,
            musts: [ "Payments or fintech experience", "Enterprise architecture reviews" ],
            fit: { score: 74, level: "senior", why: "Architecture reviews and API work fit; payments experience isn't shown.",
                   matches: { "Architecture reviews with customers" => "architecture reviews", "API integrations" => "proof-of-concept integrations" },
                   gaps: { "Payments" => "No payments or fintech product on the resume." }, background: 76, musts: %w[none resume] } },
          # Added by the AI assistant by its link (4g), on the operator's word, before a check found it.
          { title: "Partner Solutions Engineer", location: "Remote, Latin America", mode: "remote", from: 10,
            musts: [ "Partner enablement for systems integrators", "Hands-on with REST APIs" ],
            fit: { score: 79, level: "senior", why: "API work and demos fit; partner enablement shows only in the background.",
                   matches: { "REST APIs and integrations" => "proof-of-concept integrations", "Demos" => "tailored demos" },
                   gaps: { "Partner programs" => "No partner program named on the resume." }, background: 86, musts: %w[background resume] } },
          { title: "Sales Engineer, Mid-Market", location: "Mexico City, Mexico", mode: "onsite", from: 60 },
          { title: "Customer Success Manager", location: "São Paulo, Brazil", mode: "hybrid", from: 66 }
        ] },
      { key: :contoso, name: "Contoso", domain: "contoso.example", careers: "https://contoso.example/jobs", found: :resolved,
        about: "a data warehouse for operations teams",
        roles: [
          { title: "Solutions Consultant", location: "Remote, Brazil", mode: "remote", from: 72, to: 8,
            musts: [ "SQL", "Running technical evaluations" ],
            fit: { score: 84, level: "senior", why: "SQL, Metabase and technical evaluations line up with a data product.",
                   matches: { "SQL and dashboards" => "Automated pre-sales reporting", "Technical evaluations" => "RFPs and technical evaluations" },
                   gaps: { "dbt" => "dbt isn't named." }, background: 86, musts: %w[resume resume] } },
          { title: "Pre-Sales Engineer", location: "São Paulo, Brazil", mode: "hybrid", from: 50,
            musts: [ "Snowflake certification", "Python" ],
            fit: { score: 69, level: "senior", why: "A strong fit on Python and data, but the Snowflake certification it requires isn't shown.",
                   matches: { "Python and SQL" => "Python, SQL, Metabase" },
                   gaps: { "Snowflake certification" => "No Snowflake certification on the resume or background." },
                   background: 64, musts: %w[none resume] } },
          { title: "Account Executive, Brazil", location: "São Paulo, Brazil", mode: "hybrid", from: 70 },
          { title: "Solutions Engineer, Partnerships", location: "Remote, Latin America", mode: "remote", from: 45 },
          { title: "Solutions Engineer, Data Platform", location: "Remote, Brazil", mode: "remote", from: 12 }
        ] },
      { key: :fabrikam, name: "Fabrikam", domain: "fabrikam.example", careers: "https://jobs.fabrikam.example",
        board: { "vendor" => "lever", "board" => "fabrikam" }, found: :resolved,
        about: "developer tools for API testing",
        roles: [
          { title: "Senior Sales Engineer", location: "Remote, Latin America", mode: "remote", from: 68,
            musts: [ "API testing tools", "Demos to developers" ],
            fit: { score: 91, level: "senior", why: "Postman, REST APIs and developer demos: the resume reads as written for it.",
                   matches: { "REST APIs and Postman" => "REST APIs, webhooks, SSO", "Demos" => "tailored demos" },
                   gaps: {}, background: 93, musts: %w[resume resume] } },
          { title: "Sales Engineer", location: "Bogotá, Colombia", mode: "onsite", from: 55 },
          # Suggested, its description read, waiting to be weighed (by the AI assistant, in the demo's recording): its
          # certification is in the background alone, so its ATS fit is capped at 69 and its Background fit isn't.
          { title: "Solutions Engineer, Brazil", location: "São Paulo, Brazil", mode: "hybrid", from: 35,
            musts: [ "Hands-on with REST APIs", "AWS certification" ] }
        ] },
      { key: :litware, name: "Litware", domain: "litware.example", careers: "https://litware.example/careers",
        board: { "vendor" => "ashby", "board" => "litware" }, found: :resolved, by: :assistant,
        about: "a workflow automation platform",
        roles: [
          { title: "Solutions Engineer", location: "Remote, Brazil", mode: "remote", from: 56,
            musts: [ "Integrations with webhooks", "Workshops with customers" ],
            fit: { score: 82, level: "senior", why: "Webhooks, integrations and customer workshops all show on the resume.",
                   matches: { "Webhook integrations" => "proof-of-concept integrations", "Workshops" => "onboarding workshops" },
                   gaps: { "Workflow automation products" => "No workflow product named." }, background: 85, musts: %w[resume resume] } },
          { title: "Senior Solutions Engineer, Partners", location: "Remote, Latin America", mode: "remote", from: 30,
            musts: [ "Partner programs", "Workflow automation" ],
            fit: { score: 70, level: "senior", why: "Workshops and integrations fit; it is a partner team's role.",
                   matches: { "Workshops" => "onboarding workshops" }, gaps: { "Partner programs" => "No partner program on the resume." },
                   background: 77, musts: %w[background none] } },
          { title: "Technical Account Manager", location: "Remote, Brazil", mode: "remote", from: 56 },
          { title: "Solutions Architect", location: "Remote, Brazil", mode: "remote", from: 15 }
        ] },
      { key: :northwind, name: "Northwind", domain: "northwind.example", careers: "https://northwind.example/careers",
        board: { "vendor" => "workday", "board" => "northwind" }, found: :resolved,
        about: "a logistics network for retailers",
        roles: [
          { title: "Solutions Engineer", location: "São Paulo, Brazil", mode: "hybrid", from: 75, to: 24,
            musts: [ "Logistics domain", "RFPs" ],
            fit: { score: 80, level: "senior", why: "Logistics RFPs and evaluations, done for three years.",
                   matches: { "Logistics evaluations" => "logistics customers", "RFPs" => "RFPs and technical evaluations" },
                   gaps: {}, background: 81, musts: %w[resume resume] } },
          { title: "Solutions Architect, Enterprise", location: "Remote, Brazil", mode: "remote", from: 20,
            musts: [ "Kubernetes", "Enterprise deals" ],
            fit: { score: 72, level: "senior", why: "Enterprise deals fit; Kubernetes shows only in the background.",
                   matches: { "Enterprise deals" => "Partnered with account executives" },
                   gaps: { "Kubernetes" => "Not on the resume; the background names it from proofs of concept." },
                   background: 80, musts: %w[background resume] } },
          { title: "Implementation Consultant", location: "São Paulo, Brazil", mode: "onsite", from: 60 },
          { title: "Pre-Sales Engineer, Retail", location: "São Paulo, Brazil", mode: "hybrid", from: 45 }
        ] },
      { key: :woodgrove, name: "Woodgrove", domain: "woodgrove.example", careers: "https://woodgrove.example/careers",
        found: :resolved, blocked: true, about: "a banking-as-a-service platform",
        roles: [ { title: "Solutions Engineer, Fintech", location: "Remote, Brazil", mode: "remote", from: 58, link: true } ] },
      { key: :tailspin, name: "Tailspin", domain: "tailspin.example", careers: "https://tailspin.example/careers",
        candidate: "https://tailspin.example/about/team", found: :candidate, about: "fleet software for airlines",
        roles: [
          { title: "Sales Engineer, Airlines", location: "Remote, Brazil", mode: "remote", from: 25 },
          { title: "Solutions Engineer, Latin America", location: "Remote, Latin America", mode: "remote", from: 25 },
          { title: "Product Designer", location: "Lisbon, Portugal", mode: "hybrid", from: 30 }
        ] },
      { key: :wingtip, name: "Wingtip", domain: "wingtip.example", found: :none, about: "a travel marketplace", roles: [] },
      { key: :vanarsdel, name: "VanArsdel", domain: "vanarsdel.example", careers: "https://vanarsdel.example/careers",
        found: :resolved, about: "analytics for logistics",
        roles: [
          { title: "Solutions Consultant, Analytics", location: "Remote, Latin America", mode: "remote", from: 52,
            musts: [ "SQL", "Dashboards" ],
            fit: { score: 78, level: "senior", why: "SQL and Metabase dashboards fit an analytics product.",
                   matches: { "SQL dashboards" => "Automated pre-sales reporting" }, gaps: {}, background: 80, musts: %w[resume resume] } },
          { title: "Data Engineer", location: "Remote, Brazil", mode: "remote", from: 52 },
          { title: "Sales Engineer", location: "Remote, Latin America", mode: "remote", from: 33 }
        ] },
      { key: :lamna, name: "Lamna", domain: "lamna.example", careers: "https://lamna.example/careers", found: :resolved,
        about: "a staffing agency for tech roles",
        roles: [ { title: "Pre-Sales Consultant", location: "São Paulo, Brazil", mode: "onsite", from: 62 } ] }
    ].freeze

    # Companies the AI assistant proposes, a fortnight before today: never tracked until the operator says.
    PROPOSED = [
      { name: "Relecloud", domain: "relecloud.example", source: "lookalike", query: "Fabrikam",
        why: "An API-first developer platform hiring Solutions Engineers for Latin America, like Fabrikam.",
        review: { score: 82, why: "API-first, B2B, Series C, with a São Paulo office and Portuguese-speaking customers.",
                  stage: "series_c_plus", size: "201-500" } },
      { name: "Proseware", domain: "proseware.example", source: "job_board_search", query: "solutions engineer brazil",
        why: "Hiring pre-sales engineers in Brazil.",
        review: { score: 41, why: "It hires pre-sales staff out to clients: a staffing firm, which you avoid.", stage: "private",
                  size: "51-200", avoided: true } }
    ].freeze

    def company(key) = COMPANIES.find { |each| each[:key] == key.to_sym }
    def company_at(domain) = COMPANIES.find { |each| each[:domain] == domain.to_s }

    def role(company, title) = company[:roles].find { |role| role[:title] == title }

    def slug(text) = text.downcase.gsub(/[^a-z0-9]+/, "-").delete_suffix("-")

    # A role's own page: on its board's host for a board, or under the careers page.
    def role_url(company, role) = "#{company[:careers]}/#{slug(role[:title])}"

    # The day the seed takes as today (its clock travels back from it): every window is counted from it.
    class << self
      attr_writer :today

      def today = @today || Date.current
    end

    # Whether a role is listed on `on` (the seed's clock's day), by its window.
    def listed?(role, on = Date.current)
      on >= World.today - role[:from] && (role[:to].nil? || on < World.today - role[:to])
    end

    # A careers page as the app opens it for the AI assistant to read (4f): its text, and its links as [text, address].
    def page(company)
      roles = company[:roles].select { |role| listed?(role) }
      text = [ "Careers at #{company[:name]}", "#{company[:name]} builds #{company[:about]}.", "Open roles (#{roles.size})",
               *roles.map { |role| "#{role[:title]}
#{role[:location]}" }, "Benefits", "Life at #{company[:name]}" ].join("
")
      links = [ [ "Home", "https://#{company[:domain]}/" ], [ "Careers", company[:careers] ],
                *roles.map { |role| [ role[:title], role_url(company, role) ] }, [ "Privacy", "https://#{company[:domain]}/privacy" ] ]
      [ text, links ]
    end

    # The role's description, as its page shows it: what the company does, the work, and its must-haves.
    def description(company, role)
      musts = Array(role[:musts])
      <<~TEXT.strip
        #{role[:title]} at #{company[:name]}
        #{role[:location]}, #{role[:mode]}
        #{company[:name]} builds #{company[:about]}. You will lead the technical side of our sales cycle for customers in
        Latin America: discovery calls, tailored demos, proofs of concept and security reviews, beside our account executives.
        What you will do
        Run discovery with technical buyers and turn their needs into a plan for an evaluation.
        Build and present demos and proofs of concept against our APIs.
        Answer RFPs and security questionnaires, and bring what customers ask for back to product.
        What we need
        #{musts.map { |must| "#{must} (required)" }.join("\n")}
        Experience selling to customers in Brazil, in Portuguese.
        Nice to have
        Spanish. Experience with a data or developer product.
      TEXT
    end
  end
end
