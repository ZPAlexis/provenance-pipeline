module Demo
  # The demo's pipeline (5b): what happened with the applications of Demo::World's search, and what was written for them.
  # The people at its companies are made up, on .example addresses. Every claim in a letter, a note or a tailored
  # resume traces to a line of the resume (or, flagged for the operator to confirm, the background or the links), as
  # the app's writing rules ask: each cites its lines by the words they hold, found in the resume as the seed saved it.
  #
  # The in-app drafter's writing is answered from here by Demo::Worker (`drafted`, `reviewed`); the AI assistant's is
  # saved by Demo::Builder through the MCP tools' services.
  module Story
    module_function

    # The people at the companies, and who saved each: the operator on the pages, or the AI assistant through MCP.
    CONTACTS = {
      northwind: [ { name: "Beatriz Lima", role: "Talent Acquisition Partner", kind: "recruiter", email: "beatriz.lima@northwind.example" } ],
      contoso: [ { name: "Ana Ribeiro", role: "Recruiter, Brazil", kind: "recruiter", email: "ana.ribeiro@contoso.example", by: :assistant } ],
      fabrikam: [
        { name: "Daniel Reyes", role: "Head of Sales Engineering, Latin America", kind: "hiring_manager",
          notes: "On the team page; spoke at a meetup in São Paulo." },
        { name: "Marina Costa", role: "Technical Recruiter", kind: "recruiter", email: "marina.costa@fabrikam.example", by: :assistant }
      ],
      acme: [
        { name: "Lucas Almeida", role: "Talent Partner", kind: "recruiter", email: "lucas.almeida@acme.example" },
        { name: "Priya Nair", role: "Principal Solutions Engineer", kind: "interviewer", by: :assistant }
      ],
      litware: [ { name: "Rafael Souza", role: "Customer Success Lead", kind: "referrer", notes: "A friend from Trey Research, at Litware since last year." } ]
    }.freeze

    # The AI assistant's cover letter for Fabrikam, then its shorter version, which the operator edits and approves.
    FABRIKAM_LETTER = <<~TEXT.strip.freeze
      Dear Daniel,

      I'm writing about the Senior Sales Engineer role on Fabrikam's Latin America team. At Trey Research I run technical discovery and tailored demos for more than forty mid-market and enterprise deals a year across the region, and I build the proof-of-concept integrations, with REST APIs, webhooks and SSO, that customers evaluate before they buy.

      My proofs of concept are built on REST APIs, webhooks and Postman, so a tool for testing APIs is one I would demo as its user. I also lead the security questionnaires and architecture reviews with customers' IT teams that slow enterprise deals down, and before Trey Research I answered RFPs and ran technical evaluations for logistics customers in Brazil and Mexico.

      I'd welcome a conversation about the team's plans for Latin America.

      Best regards,
    TEXT
    FABRIKAM_LETTER_SHORTER = <<~TEXT.strip.freeze
      Dear Daniel,

      I'd like to bring my pre-sales work to Fabrikam's Latin America team as its Senior Sales Engineer.

      At Trey Research I run technical discovery and tailored demos for more than forty deals a year across the region, and build the proofs of concept customers evaluate: integrations with REST APIs, webhooks and SSO, tested in Postman. A tool for testing APIs is one I'd demo as its user.

      I also lead the security questionnaires and architecture reviews enterprise deals stop on, and before Trey Research I answered RFPs for logistics customers in Brazil and Mexico.

      I'd welcome a conversation about the team's plans for the region.

      Best regards,
    TEXT
    # The operator's one edit before approving it.
    FABRIKAM_LETTER_EDIT = [ "I'd welcome a conversation about the team's plans for the region.",
                             "I'd welcome a conversation, in English, Portuguese or Spanish, about the team's plans for the region." ].freeze
    FABRIKAM_LETTER_LINES = [ [ "technical discovery", "Demos to developers" ], [ "proof-of-concept integrations", "API proofs of concept" ],
                              [ "REST APIs, webhooks, SSO", "API testing tools" ], [ "security questionnaires", "Enterprise deals" ],
                              [ "RFPs and technical evaluations", "Latin American customers" ] ].freeze

    # The AI assistant's outreach note to the friend at Litware.
    LITWARE_NOTE = {
      subject: "Litware's Solutions Engineer role",
      body: <<~TEXT.strip,
        Hi Rafael,

        Thanks for telling me Litware is hiring in Brazil. I've read the Solutions Engineer role, and it is close to my work: proof-of-concept integrations with webhooks and REST APIs at Trey Research, and onboarding workshops for customers before that.

        Would you be comfortable referring me, or telling me who leads the team? I'm happy to send a short note you can forward.

        Thanks again,
      TEXT
      lines: [ [ "proof-of-concept integrations", "Integrations with webhooks" ], [ "onboarding workshops", "Workshops with customers" ] ]
    }.freeze

    # Resumes tailored by the AI assistant: each change cites the lines behind it, the resume's, or (flagged for the
    # operator to confirm) the background's or the links'.
    TAILORED = {
      fabrikam: {
        body: <<~TEXT.strip,
          Senior Solutions Engineer, São Paulo, Brazil
          Portuguese (native), English (fluent), Spanish (conversational)
          Summary
          Solutions engineer for technical buyers: API proofs of concept, tailored demos and security reviews, across Latin America.
          Experience
          Senior Solutions Engineer, Trey Research (B2B analytics SaaS), 2022 to now
          Built proof-of-concept integrations with REST APIs, webhooks and SSO (SAML, OIDC), tested in Postman, for evaluating customers
          Built a proof of concept connecting a CRM to a data warehouse through webhooks, in two weeks, for a retail customer in Brazil
          Ran technical discovery and tailored demos for 40+ mid-market and enterprise deals a year across Latin America
          Partnered with account executives on deals from $50k to $400k ARR, raising the technical win rate by a third
          Built and kept the demo environment and its seed data, in Python and SQL
          Led security questionnaires and architecture reviews with customers' IT and security teams
          Solutions Engineer, Wide World Importers (logistics platform), 2019 to 2022
          Supported the sales team on RFPs and technical evaluations for logistics customers in Brazil and Mexico
          Ran onboarding workshops and handed accounts over to implementation and customer success
          Implementation Analyst, Adventure Works (ERP consultancy), 2016 to 2019
          Configured ERP modules and data migrations for manufacturing customers
          Skills
          REST APIs, webhooks, SSO (SAML, OIDC), Postman
          Technical discovery, demos, proofs of concept, RFPs and security reviews
          Python, SQL, Metabase, Salesforce, HubSpot
          Education
          B.Sc. Information Systems, Bellows College, 2015
        TEXT
        changes: {
          "API proofs of concept first in the Trey Research role, with Postman" => { resume: [ "proof-of-concept integrations", "Postman" ] },
          "A summary for a developer-tools team" => { resume: [ "technical discovery", "security questionnaires" ] },
          "The webhook proof of concept for a retail customer, from your links" => { background: "proof of concept that connected" },
          "The API skills line first" => { resume: [ "REST APIs, webhooks, SSO" ] },
          "The ERP training line left out, less relevant here" => { resume: [ "Trained customer teams" ] }
        },
        gaps: { "API testing tools as a product" => "The resume shows Postman in use, not a testing product sold." }
      },
      northwind: {
        body: <<~TEXT.strip,
          Senior Solutions Engineer, São Paulo, Brazil
          Portuguese (native), English (fluent), Spanish (conversational)
          Experience
          Senior Solutions Engineer, Trey Research (B2B analytics SaaS), 2022 to now
          Partnered with account executives on enterprise deals from $50k to $400k ARR, raising the technical win rate by a third
          Led security questionnaires and architecture reviews with customers' IT and security teams
          Ran technical discovery and tailored demos for 40+ mid-market and enterprise deals a year across Latin America
          Built proof-of-concept integrations with REST APIs, webhooks and SSO (SAML, OIDC), deployed with Kubernetes and Terraform
          Solutions Engineer, Wide World Importers (logistics platform), 2019 to 2022
          Supported the sales team on RFPs and technical evaluations for logistics customers in Brazil and Mexico
          Ran onboarding workshops and handed accounts over to implementation and customer success
          Automated pre-sales reporting with SQL and Metabase dashboards
          Implementation Analyst, Adventure Works (ERP consultancy), 2016 to 2019
          Configured ERP modules and data migrations for manufacturing customers
          Skills
          Technical discovery, demos, proofs of concept, RFPs and security reviews
          REST APIs, webhooks, SSO (SAML, OIDC); Kubernetes and Terraform in proofs of concept
          Python, SQL, Metabase, Salesforce, HubSpot
          Certifications
          AWS Certified Cloud Practitioner, 2023
          Education
          B.Sc. Information Systems, Bellows College, 2015
        TEXT
        changes: {
          "Enterprise deals and security reviews first" => { resume: [ "Partnered with account executives", "security questionnaires" ] },
          "Kubernetes and Terraform, from proofs of concept, from your background" => { background: "Kubernetes" },
          "The AWS certification, from your background" => { background: "AWS Certified" },
          "The logistics years kept: Northwind's own market" => { resume: [ "logistics customers" ] }
        },
        gaps: { "Kubernetes in production" => "The background shows it in proofs of concept, not run as an operator: say so if asked." }
      }
    }.freeze

    # Resume reviews: by the in-app drafter for Acme's role, and by the AI assistant for Northwind's.
    REVIEWS = {
      [ :acme, "Senior Solutions Engineer, Latin America" ] => {
        strengths: {
          "Discovery and demos across Latin America, the role's core" => { resume: "technical discovery" },
          "API proofs of concept with webhooks and SSO" => { resume: "proof-of-concept integrations" },
          "Partner enablement for three systems integrators (from your background)" => { background: "partner enablement" },
          "A webhook proof of concept for a retail customer in Brazil (from your links)" => { background: "proof of concept that connected" }
        },
        gaps: { "Payments domain" => "No payments product or customer on the resume." },
        suggestions: {
          "Name the payment flows a demo covered, if one did" => { resume: "tailored demos" },
          "Add the AWS certification to Skills" => { background: "AWS Certified" }
        },
        note: "A strong match: the payments domain is the gap the interviews will probe."
      },
      [ :northwind, "Solutions Architect, Enterprise" ] => {
        strengths: {
          "Enterprise deals beside account executives" => { resume: "Partnered with account executives" },
          "Logistics customers: Northwind's own market" => { resume: "logistics customers" },
          "Kubernetes and Terraform from proofs of concept (from your background)" => { background: "Kubernetes" }
        },
        gaps: { "Kubernetes" => "Not on the resume; the background shows it from proofs of concept, not as an operator." },
        suggestions: {
          "Bring the Kubernetes proofs of concept onto the resume, as the background words them" => { background: "Kubernetes" },
          "Lead with the security reviews: enterprise buyers ask for them first" => { resume: "security questionnaires" },
          "Mention the CRM-to-warehouse proof of concept (from your links)" => { background: "proof of concept that connected" }
        },
        note: "The background closes the Kubernetes gap only if it is on the resume a recruiter reads."
      }
    }.freeze

    # The in-app drafter's cover letter for Acme's role.
    DRAFTED = {
      [ :acme, "Senior Solutions Engineer, Latin America", "cover_letter" ] => {
        body: <<~TEXT.strip,
          Dear Acme hiring team,

          I'm applying for the Senior Solutions Engineer role for Latin America. At Trey Research, a B2B analytics company, I run technical discovery and tailored demos for more than forty mid-market and enterprise deals a year across Latin America, beside account executives on deals from $50k to $400k ARR.

          Much of that work is what your role describes: proof-of-concept integrations with REST APIs, webhooks and SSO for customers in evaluation, and the security questionnaires and architecture reviews that follow. I work in Portuguese, English and Spanish.

          Payments would be a new domain for me; the API work around it would not.

          Kind regards,
        TEXT
        drew_on: [ [ "technical discovery", "Discovery and demos across Latin America" ], [ "Partnered with account executives", "Enterprise deals" ],
                   [ "proof-of-concept integrations", "Hands-on with REST APIs" ], [ "security questionnaires", "Security reviews" ],
                   [ "Portuguese (native)", "Fluent Portuguese and English" ] ],
        gaps: { "Payments domain" => "No payments product on the resume: the letter says so plainly." },
        notes: "In English, the description's language."
      }
    }.freeze

    # What the in-app drafter writes for a role at a company (by its name), of a kind; nil when the demo has none.
    def drafted(company_name, title, kind) = DRAFTED[[ key(company_name), title, kind ]]

    # What the in-app drafter's review of a role says; nil when the demo has none.
    def reviewed(company_name, title) = REVIEWS[[ key(company_name), title ]]

    def key(company_name) = World::COMPANIES.find { |company| company[:name] == company_name }&.dig(:key)
  end
end
