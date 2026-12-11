require "active_support/testing/time_helpers"

module Demo
  # Writes the demo's made-up search day by day, over the two months before today, through the app's own write paths:
  # the operator's pages' services, the verifier's checks and the in-app drafter run by the check job from Demo::Worker's
  # made-up pages, the fit scorer, and the AI assistant's saves, each under a credential for that one call as the MCP
  # server issues them. So the audit log, the credentials, the costs and the badges are the app's own. The steps are
  # set out by subject, then run in date order, each at its own minute on the seed's clock (time travel, in this
  # process alone), so every step finds the record as it stood that day, and it reads in the order it happened.
  #
  # Run only by Demo.seed!, after its guards, into the database it just made.
  class Builder
    include ActiveSupport::Testing::TimeHelpers

    OPERATOR = AuditEvent::OPERATOR
    ASSISTANT = AuditEvent::ASSISTANT
    # The model the AI assistant reports being.
    MODEL = "claude-opus-5-5".freeze

    def initialize(report: ->(line) { puts line })
      @report = report
      @today = Date.current
      @minutes = Hash.new(0)
      @steps = []
    end

    def build!
      World.today = @today
      # The watch and fit (part one).
      profile!
      companies!
      first_fits!
      background!
      more_companies!
      fits_and_reviews!
      checks_over_time!
      proposals!
      # The pipeline, the writing and governance (part two).
      applications!
      writing!
      review_queue!
      stopped_run!
      added_by_link!
      pages_read!
      run_steps!
      said
    ensure
      World.today = nil
    end

    private

    # --- The clock ---

    # A step on the day `days` before today, run with the others in date order (a day's in the order they were set out).
    def on(days, &block) = @steps << [ days, @steps.size, block ]

    # Each step on its day, at its own minute from 9:00 UTC.
    def run_steps!
      @steps.sort_by { |days, order, _| [ -days, order ] }.each do |days, _, block|
        minute = (@minutes[days] += 7)
        travel_to((@today - days).in_time_zone("UTC").change(hour: 9) + minute.minutes, &block)
      end
    end

    # --- Who writes ---

    # The AI assistant's save through MCP: a credential for that one call, holding that tool's scopes alone.
    def as_assistant(tool, *scopes, &block) = Authority.run(ASSISTANT, scopes: scopes, purpose: "mcp: #{tool}", ttl: Authority::ONE, &block)

    # A check, as the pages' "Check now" starts it, run by the check job with the demo's worker. `free`: a free check (4f).
    def check!(record, free: false, requested_by: OPERATOR)
      role = record.is_a?(Posting)
      run = CheckRun.create!(kind: role ? "role" : "company", company: role ? record.company : record, posting: (record if role),
                             requested_by: requested_by, ceiling_usd: Verifier::CheckNow.ceiling(record),
                             request: free ? { "mode" => "free" } : {})
      perform!(run, role ? "check" : "verify", free:)
    end

    # Every tracked company checked at once, as the Roles page's "Check all tracked companies" (or, free, "Check free").
    def check_all!(free: false)
      run = CheckRun.create!(kind: "all", requested_by: OPERATOR, ceiling_usd: free ? 0 : Verifier::CheckAll.plan.ceiling,
                             request: free ? { "mode" => "free" } : {})
      perform!(run, "verify", free:)
    end

    def describe!(posting)
      run = CheckRun.create!(kind: "describe", company: posting.company, posting: posting, requested_by: OPERATOR, ceiling_usd: 0)
      perform!(run, "describe")
    end

    # Roles weighed by the app's own fit scorer, as "Weigh its fit" or the Roles page's batch asks.
    # `revoke`: the operator's note as they revoke the run's credential while it runs (its next write is refused).
    def weigh!(postings, revoke: nil)
      run = CheckRun.create!(kind: "fit", company: (postings.first.company if postings.one?), posting: (postings.first if postings.one?),
                             requested_by: OPERATOR, ceiling_usd: (FitScores.estimate * postings.size).round(4),
                             request: { "posting_ids" => postings.map(&:id) })
      perform!(run, "fit", revoke:)
    end

    def perform!(run, name, free: false, revoke: nil)
      CheckNowJob.perform_now(run, worker: Worker.new(name, free:, revoke:))
      run.reload.tap do |done|
        raise "the demo's #{run.kind} run failed: #{done.error}" if done.status == "failed" && !free && !revoke
        raise "the demo's #{run.kind} run wasn't refused once its credential was revoked" if revoke && !done.error.to_s.include?("Denied")
      end
    end

    # --- The record, day by day ---

    def profile!
      on(62) do
        @profile = SearchProfile.new(World::PROFILE)
        SearchProfile.transaction do
          @profile.save!
          AuditEvent.record_write!(@profile, actor: OPERATOR, reasoning: "Saved on the Profile page.", digest: CompanyPreferences::PRIVATE)
        end
      end
      on(62) { Resumes.keep!(@profile, text: World::RESUME) }
      on(62) { ProfileLinks.keep!(@profile, World::LINKS.map { |link| link.slice(:label, :url) }) }
      on(62) { perform!(CheckRun.create!(kind: "links", requested_by: OPERATOR, ceiling_usd: 0), "portfolio") }
      on(61) { CompanyPreferences.save!(@profile, World::PREFERENCES) }
    end

    # The first companies, added by hand and checked: their careers pages found, their roles read, and what fits the
    # search profile suggested by the suggester; the operator tracks the roles they want, and has their descriptions read.
    def companies!
      %i[acme contoso fabrikam].each { |key| add!(key, 58) }
      on(57) { track!(:acme, "Senior Solutions Engineer, Latin America", "Remote and Latin America: what I'm after.") }
      on(57) { track!(:acme, "Solutions Engineer, Enterprise", "Enterprise deals, in São Paulo.") }
      on(57) { track!(:contoso, "Solutions Consultant", "A data product, remote.") }
      on(57) { track!(:fabrikam, "Senior Sales Engineer", "Developer tools: the best fit so far.") }
      on(57) { tracked.each { |posting| describe!(posting) } }

      add!(:northwind, 55)
      add!(:woodgrove, 55)
      on(55) do
        company = Company.find_by!(domain: "woodgrove.example")
        world = World.company(:woodgrove)
        role = world[:roles].first
        Verifier::Capture.role!(link: World.role_url(world, role), title: role[:title], company: company,
                                note: "Pasted from the newsletter that announced it.")
      end
      on(55) { check!(posting(:woodgrove, "Solutions Engineer, Fintech")) }
      add!(:tailspin, 54)
      add!(:wingtip, 54)

      # Litware, added from chat by the AI assistant, on the operator's word, then checked from its page.
      on(53) do
        as_assistant("add_by_link", "watchlist:curate") do
          Verifier::AddByLink.company!("https://litware.example", reason: "A friend works there and says they're hiring in Brazil.",
                                                                  name: "Litware")
        end
      end
      on(53) { check!(Company.find_by!(domain: "litware.example")) }
      on(53) { track!(:litware, "Solutions Engineer", "Integrations work, remote.") }
      on(53) { track!(:northwind, "Solutions Engineer", "Logistics: three years of it on the resume.") }
      on(53) { [ posting(:litware, "Solutions Engineer"), posting(:northwind, "Solutions Engineer") ].each { |each| describe!(each) } }
    end

    # Two roles weighed in the app, by the fit scorer, before the background was saved.
    def first_fits!
      on(52) { weigh!([ posting(:acme, "Senior Solutions Engineer, Latin America"), posting(:contoso, "Solutions Consultant") ]) }
    end

    def background!
      on(50) { Backgrounds.keep!(@profile, World::BACKGROUND) }
    end

    def more_companies!
      add!(:vanarsdel, 48)
      on(48) { track!(:vanarsdel, "Solutions Consultant, Analytics", "Analytics for logistics: SQL and dashboards.") }
      on(48) { describe!(posting(:vanarsdel, "Solutions Consultant, Analytics")) }

      add!(:lamna, 48)
      on(48) do
        company = Company.find_by!(domain: "lamna.example")
        world = World.company(:lamna)
        role = world[:roles].first
        Verifier::Capture.role!(link: World.role_url(world, role), title: role[:title], company: company)
      end
      on(47) do
        Verifier::Tracking.dismiss_company!(Company.find_by!(domain: "lamna.example"),
                                            note: "A staffing agency: it places pre-sales people with its clients. Not for me.")
      end
    end

    # The AI assistant weighs the tracked roles against the resume and the background, and reviews their companies
    # against the company preferences.
    def fits_and_reviews!
      [ [ :acme, "Solutions Engineer, Enterprise" ], [ :fabrikam, "Senior Sales Engineer" ],
        [ :litware, "Solutions Engineer" ], [ :northwind, "Solutions Engineer" ],
        [ :vanarsdel, "Solutions Consultant, Analytics" ] ].each { |key, title| on(46) { assistant_fit!(key, title) } }
      %i[acme contoso fabrikam litware northwind].each { |key| on(45) { review!(key) } }
    end

    # Checks over the following weeks: the roles confirmed, one gone, new ones found; the preferences changed, so two
    # reviews go stale; the newest roles weighed.
    def checks_over_time!
      on(40) { check_all! }
      on(39) { track!(:contoso, "Pre-Sales Engineer", "New this week: worth weighing.") }
      on(39) { archive!(:contoso, "Solutions Engineer, Partnerships", "Partnerships, not pre-sales: not the work I'm after.") }
      on(39) { describe!(posting(:contoso, "Pre-Sales Engineer")) }
      on(38) { assistant_fit!(:contoso, "Pre-Sales Engineer") }
      on(30) { CompanyPreferences.save!(@profile, World::PREFERENCES_LATER) }
      %i[acme contoso litware].each { |key| on(29) { review!(key) } }
      on(29) { assistant_fit!(:contoso, "Solutions Consultant") }
      on(21) { check_all! }
      on(19) { describe!(posting(:fabrikam, "Solutions Engineer, Brazil")) } # read, left to weigh
      on(20) { archive!(:vanarsdel, "Sales Engineer", "Quota-carrying: a weaker fit, as the background says.") }
      on(18) { check!(Company.find_by!(domain: "northwind.example")) }
      on(18) { track!(:northwind, "Solutions Architect, Enterprise", "Remote, and enterprise: worth weighing.") }
      on(18) { describe!(posting(:northwind, "Solutions Architect, Enterprise")) }
      on(17) { assistant_fit!(:northwind, "Solutions Architect, Enterprise") }
      on(6) { check_all!(free: true) }
      on(2) { check!(posting(:acme, "Senior Solutions Engineer, Latin America")) }
    end

    # Two companies the AI assistant proposed, each reviewed: one a likely fit, one capped as what the operator avoids.
    def proposals!
      World::PROPOSED.each do |proposed|
        on(14) do
          as_assistant("suggest_companies", "companies:suggest") do
            candidate = Verifier::Proposals::Candidate.new(name: proposed[:name], domain: proposed[:domain], why: proposed[:why],
                                                           source: proposed[:source], query: proposed[:query])
            Verifier::Proposals.propose!([ candidate ], reported_model: MODEL)
          end
        end
        on(14) { review!(Company.find_by!(domain: proposed[:domain]), proposed[:review]) }
      end
    end

    # --- The pipeline (part two) ---

    # An application at every stage, and three closed: each started and moved by the operator on the day it happened,
    # with what happened along the way, logged by the operator or by the AI assistant on their word, and the people met.
    def applications!
      # Withdrawn: Northwind's first role, moved on-site, and taken down soon after.
      on(52) { start!(:northwind, "Solutions Engineer", "applied", "Applied on its careers page.") }
      on(52) { log!(:northwind, "Solutions Engineer", "applied", "Applied on Northwind's careers page, with the resume as it is.") }
      on(47) { contact!(:northwind, "Beatriz Lima", for_role: "Solutions Engineer") }
      on(47) do
        log!(:northwind, "Solutions Engineer", "call", "Recruiter screen with Beatriz: the logistics years landed well. Next, a panel.",
             with: "Beatriz Lima")
      end
      on(46) { move!(:northwind, "Solutions Engineer", "interviewing") }
      on(41) { log!(:northwind, "Solutions Engineer", "interview", "Panel with the sales engineering team: an RFP walked through.") }
      on(26) do
        log!(:northwind, "Solutions Engineer", "email", "Beatriz: the role moves on-site in São Paulo, five days a week.", with: "Beatriz Lima")
      end
      on(26) { move!(:northwind, "Solutions Engineer", "withdrawn", "On-site five days a week isn't what I'm after.") }

      # Rejected: Contoso's Solutions Consultant, for dbt.
      on(50) { start!(:contoso, "Solutions Consultant", "applied", "Applied through its careers page.") }
      on(50) { log!(:contoso, "Solutions Consultant", "applied", "Applied with the resume as it is.") }
      on(44) { contact!(:contoso, "Ana Ribeiro", for_role: "Solutions Consultant") }
      on(44) do
        log!(:contoso, "Solutions Consultant", "email", "Ana wrote back: a first call next week.", with: "Ana Ribeiro", by: :assistant)
      end
      on(38) { move!(:contoso, "Solutions Consultant", "interviewing") }
      on(38) do
        log!(:contoso, "Solutions Consultant", "call", "First call with Ana: the team works in dbt every day, which I haven't used.",
             with: "Ana Ribeiro", by: :assistant)
      end
      on(30) { log!(:contoso, "Solutions Consultant", "email", "They went with someone who has used dbt.", with: "Ana Ribeiro") }
      on(30) { move!(:contoso, "Solutions Consultant", "rejected", "Rejected after the first call: dbt.") }

      # No response: VanArsdel.
      on(45) { start!(:vanarsdel, "Solutions Consultant, Analytics", "applied", "Applied on its careers page.") }
      on(45) { log!(:vanarsdel, "Solutions Consultant, Analytics", "applied", "Applied with the resume as it is.") }
      on(31) { log!(:vanarsdel, "Solutions Consultant, Analytics", "email", "Followed up with the hiring team: no answer.") }
      on(14) { move!(:vanarsdel, "Solutions Consultant, Analytics", "no_response", "A month and a half without an answer.") }

      # Offer: Fabrikam, the best fit, from interest to an offer.
      on(56) { start!(:fabrikam, "Senior Sales Engineer", "interested", "The best fit so far.") }
      on(50) { move!(:fabrikam, "Senior Sales Engineer", "preparing") }
      on(49) { contact!(:fabrikam, "Daniel Reyes", for_role: "Senior Sales Engineer") }
      on(47) { move!(:fabrikam, "Senior Sales Engineer", "applied") }
      on(47) { log!(:fabrikam, "Senior Sales Engineer", "applied", "Applied with the approved letter and the tailored resume.") }
      on(43) { contact!(:fabrikam, "Marina Costa", for_role: "Senior Sales Engineer") }
      on(43) do
        log!(:fabrikam, "Senior Sales Engineer", "call", "Recruiter screen with Marina: the salary band, then a technical interview.",
             with: "Marina Costa", by: :assistant)
      end
      on(42) { move!(:fabrikam, "Senior Sales Engineer", "interviewing") }
      on(35) do
        log!(:fabrikam, "Senior Sales Engineer", "interview", "Hiring manager interview with Daniel: a webhook proof of concept, walked through.",
             with: "Daniel Reyes")
      end
      on(28) { log!(:fabrikam, "Senior Sales Engineer", "assessment", "Take-home: a demo of their API testing tool, for a sample customer.") }
      on(21) { log!(:fabrikam, "Senior Sales Engineer", "interview", "Panel demo to four engineers. It went well.") }
      on(6) do
        log!(:fabrikam, "Senior Sales Engineer", "offer", "Offer by email from Marina: senior level, remote from São Paulo.",
             with: "Marina Costa", by: :assistant)
      end
      on(6) do
        assistant_note!(:fabrikam, "Senior Sales Engineer", note: "Offer received: senior level, remote from São Paulo, an answer due next week.",
                                                            pay: "R$ 26,000 to 30,000 a month",
                                                            reason: "The operator pasted the offer email and asked to note it, with their range.")
      end
      on(5) { move!(:fabrikam, "Senior Sales Engineer", "offer", "Moved the day after the email.", day: Date.current - 1) }

      # Interviewing: Acme's role for Latin America.
      on(44) { start!(:acme, "Senior Solutions Engineer, Latin America", "preparing", "Readying the letter and the resume.") }
      on(40) { move!(:acme, "Senior Solutions Engineer, Latin America", "applied") }
      on(40) { log!(:acme, "Senior Solutions Engineer, Latin America", "applied", "Applied with the drafter's letter, as written.") }
      on(33) { contact!(:acme, "Lucas Almeida", for_role: "Senior Solutions Engineer, Latin America") }
      on(33) do
        log!(:acme, "Senior Solutions Engineer, Latin America", "call", "Screen with Lucas: the team, the territory, the process.",
             with: "Lucas Almeida")
      end
      on(32) { move!(:acme, "Senior Solutions Engineer, Latin America", "interviewing") }
      on(20) { contact!(:acme, "Priya Nair", for_role: "Senior Solutions Engineer, Latin America") }
      on(20) do
        log!(:acme, "Senior Solutions Engineer, Latin America", "interview",
             "Technical interview with Priya: payment flows, and an SSO question.", with: "Priya Nair", by: :assistant)
      end
      on(9) do
        assistant_note!(:acme, "Senior Solutions Engineer, Latin America",
                        note: "Final round: a live demo to the payments team. Ready a webhook retry story and one payment flow.",
                        reason: "The operator asked to note what Lucas said about the final round.")
      end
      # Booked ahead, as an interview can be.
      on(3) do
        log!(:acme, "Senior Solutions Engineer, Latin America", "interview", "Final round: a live demo to the payments team.",
             with: "Lucas Almeida", day: Date.current + 5)
      end

      # Applied: Litware, through the friend who works there.
      on(30) { contact!(:litware, "Rafael Souza") }
      on(30) { start!(:litware, "Solutions Engineer", "interested", "Rafael can refer me.") }
      on(30) { Contacts.link!(contact(:litware, "Rafael Souza"), application(:litware, "Solutions Engineer")) }
      on(27) { log!(:litware, "Solutions Engineer", "email", "Sent Rafael the note; he referred me the same day.", with: "Rafael Souza") }
      on(24) { move!(:litware, "Solutions Engineer", "applied", "Through Rafael's referral.") }
      on(12) { log!(:litware, "Solutions Engineer", "email", "Litware's recruiter wrote: a first call is being scheduled.", by: :assistant) }

      # Preparing: Northwind's new role, its resume tailored.
      on(16) { start!(:northwind, "Solutions Architect, Enterprise", "preparing", "Kubernetes is the gap: tailoring the resume first.") }

      # Interested: Contoso's role capped at 69 by a certification.
      on(37) { start!(:contoso, "Pre-Sales Engineer", "interested", "Capped at 69 for the Snowflake certification: worth asking.") }
      on(36) do
        assistant_note!(:contoso, "Pre-Sales Engineer", note: "The recruiter's post says the Snowflake certification can be earned within 90 days of joining.",
                                                         reason: "The operator asked to keep this beside the capped fit.")
      end
    end

    # What was written for the applications: the AI assistant's letters (one in two versions, the second approved), its
    # outreach note and tailored resumes; the in-app drafter's letter and review; and the assistant's review.
    def writing!
      on(49) { assistant_draft!(:fabrikam, "Senior Sales Engineer", kind: "cover_letter", body: Story::FABRIKAM_LETTER, lines: Story::FABRIKAM_LETTER_LINES) }
      on(48) do
        first = application(:fabrikam, "Senior Sales Engineer").drafts.find_by!(kind: "cover_letter")
        assistant_draft!(:fabrikam, "Senior Sales Engineer", kind: "cover_letter", body: Story::FABRIKAM_LETTER_SHORTER,
                                                             lines: Story::FABRIKAM_LETTER_LINES.first(4), revises: first,
                                                             note: "Shorter, as asked: the API demos first.")
      end
      on(48) do
        draft = application(:fabrikam, "Senior Sales Engineer").drafts.where(kind: "cover_letter").newest_first.first
        Drafts.edit!(draft, body: draft.body.sub(*Story::FABRIKAM_LETTER_EDIT))
      end
      on(48) { Drafts.approve!(application(:fabrikam, "Senior Sales Engineer").drafts.where(kind: "cover_letter").newest_first.first) }
      on(48) { assistant_tailored!(:fabrikam, "Senior Sales Engineer") }

      on(43) { drafter!(:acme, "Senior Solutions Engineer, Latin America", "draft", kind: "cover_letter") }
      on(42) { drafter!(:acme, "Senior Solutions Engineer, Latin America", "review") }
      on(41) { Drafts.approve!(application(:acme, "Senior Solutions Engineer, Latin America").drafts.find_by!(kind: "cover_letter")) }

      on(29) do
        note = Story::LITWARE_NOTE
        assistant_draft!(:litware, "Solutions Engineer", kind: "outreach", subject: note[:subject], body: note[:body], lines: note[:lines],
                                                         contact: contact(:litware, "Rafael Souza"))
      end
      on(28) { Drafts.approve!(application(:litware, "Solutions Engineer").drafts.find_by!(kind: "outreach")) }

      on(15) { assistant_review!(:northwind, "Solutions Architect, Enterprise") }
      on(15) { assistant_tailored!(:northwind, "Solutions Architect, Enterprise") }
    end

    # --- Governance (part two) ---

    # The AI assistant's recommendations on the review queue: one the operator accepts (Tailspin's careers page, then
    # checked), one left for them to decide (Wingtip), and one item without one (Woodgrove's role, unconfirmed).
    def review_queue!
      tailspin = World.company(:tailspin)
      on(12) do
        recommend!(:tailspin, decision: "set_page", url: tailspin[:careers], confidence: "high",
                              reasoning: "The page found is Tailspin's team page, which lists its leadership, not roles. Its footer " \
                                         "links to a careers page listing two open roles.",
                              checked: [ "#{tailspin[:candidate]}: the leadership team, no roles",
                                         "#{tailspin[:careers]}: two open roles, linked from every page's footer" ])
      end
      on(12) do
        recommend!(:wingtip, decision: "leave", confidence: "medium",
                             reasoning: "Wingtip's site has no careers page, and no job board carries its name. Its roles appear in " \
                                        "posts on its social pages, which the app doesn't read: leave it until a page shows up.",
                             checked: [ "https://wingtip.example/: no careers link", "A search for its name on the job boards: nothing" ])
      end
      on(11) do
        ReviewRecommendations.accept!(open_item(:tailspin), check: ->(_) { raise ArgumentError, "accepting a page asks for no check" })
      end
      on(11) { check!(Company.find_by!(domain: tailspin[:domain])) }
    end

    # A weighing the operator stopped by revoking its credential on the Agents page: its next write was refused and
    # recorded as such. Then the one role they meant, weighed.
    def stopped_run!
      on(10) do
        weigh!([ posting(:acme, "Solutions Architect, Payments"), posting(:litware, "Senior Solutions Engineer, Partners") ],
               revoke: "Asked for the wrong roles: the Partners role is a partner team's.")
      end
      on(10) { weigh!([ posting(:acme, "Solutions Architect, Payments") ]) }
      on(10) { archive!(:litware, "Senior Solutions Engineer, Partners", "A partner team's role: not what I'm after.") }
    end

    # A role added by the AI assistant by its link, on the operator's word (4g): checked at once, free, its description
    # read, then weighed by the assistant, as the add_by_link prompt does it.
    def added_by_link!
      acme = World.company(:acme)
      role = World.role(acme, "Partner Solutions Engineer")
      on(9) do
        added = as_assistant("add_by_link", "watchlist:curate") do
          Verifier::AddByLink.role!(World.role_url(acme, role), reason: "Its hiring manager posted it: partner work, remote.",
                                                                title: role[:title])
        end
        Verifier::AddByLink.run!(added, worker: Worker.new("check", free: true))
        Verifier::Descriptions.read!([ added.posting ], purpose: "mcp: add_by_link, its description", issued_by: ASSISTANT,
                                                         worker: Worker.new("describe"))
      end
      on(9) { assistant_fit!(:acme, "Partner Solutions Engineer") }
    end

    # The pages the free check left (4f), read by the AI assistant from the pages the app opened for it, then checked free
    # from what it read: the verdicts "from a page it read".
    def pages_read!
      %i[contoso vanarsdel].each { |key| on(5) { read_page!(key) } }
    end

    # --- Steps ---

    # A company added on the Companies page, then checked: its careers page found, its roles read.
    def add!(key, days)
      world = World.company(key)
      on(days) { Verifier::Capture.company!(world[:domain], name: world[:name], actor: OPERATOR) }
      on(days) { check!(Company.find_by!(domain: world[:domain])) }
    end

    def posting(key, title) = Company.find_by!(domain: World.company(key)[:domain]).postings.find_by!(role_title: title)

    def tracked = Posting.where(tracking: "tracked").where.missing(:role_descriptions).to_a

    def track!(key, title, note) = Verifier::Tracking.track!(posting(key, title), note: note)

    def archive!(key, title, note) = Verifier::Tracking.dismiss!(posting(key, title), note: note)

    def assistant_fit!(key, title)
      role_record = posting(key, title)
      world = World.company(key)
      spec = World.role(world, title).fetch(:fit)
      resume = @profile.resumes.newest_first.first
      background = Backgrounds.newest(@profile)
      reading = Worker::Reading.new(resume.text, background&.numbered_lines&.map { |number, line, part| { line: number, text: line, part: part } })
      musts = reading.musts(World.role(world, title), spec).map do |must|
        must.merge(lines: must[:lines].pluck(:line), background_lines: must[:background_lines].pluck(:line))
      end
      as_assistant("save_fit_score", "fit:write") do
        FitScores.save!(
          role_record, score: spec[:score], why: spec[:why], level: spec[:level], resume_version: resume.version,
          matches: spec[:matches].map { |point, words| { point: point, lines: reading.resume(words).pluck(:line) } },
          gaps: spec[:gaps].map { |asks, note| { asks: asks, note: note } }, reported_model: MODEL, must_haves: musts,
          background: (if background && spec[:background]
                         { version: background.version, score: spec[:background], why: "#{spec[:why]} The background adds to it.",
                           covered: [], preferences: [] }
                       end)
        )
      end
    end

    # A company reviewed by the AI assistant against the company preferences, with what it found and where.
    def review!(company_or_key, given = nil)
      company = company_or_key.is_a?(Company) ? company_or_key : Company.find_by!(domain: World.company(company_or_key)[:domain])
      world = World.company_at(company.domain)
      given ||= { score: 70 + (company.name.sum % 22), why: "#{company.name} builds #{world[:about]}: a B2B product with a " \
                                                            "technical buyer and customers in Latin America.",
                  stage: "series_c_plus", size: "201-500" }
      about = world ? world[:about] : "a product"
      sources = [ "https://#{company.domain}/about", "https://#{company.domain}/customers" ]
      points = [
        { about: "wants", preference: "A technical buyer, an API-first product", verdict: "match", evidence: "It builds #{about}.", sources: sources },
        { about: "stage", preference: "Series B or later", verdict: "match", evidence: "Its last round was a Series C.", sources: sources.first(1) },
        { about: "places", preference: "Brazil, Latin America", verdict: "match", evidence: "It hires remotely across Latin America.", sources: sources }
      ]
      if given[:avoided]
        points << { about: "avoids", preference: "Agencies and staffing firms", verdict: "miss",
                    evidence: "It places its engineers with client companies.", sources: sources.first(1) }
      end
      as_assistant("save_company_review", "company_reviews:write") do
        CompanyReviews.save!(company, score: given[:score], why: given[:why], preferences_version: @profile.reload.company_preferences_version,
                                      stage: given[:stage], size: given[:size], business_model: "b2b", industries: [ "Developer tools" ],
                                      regions: [ "Latin America" ], points: points, sources: sources, reported_model: MODEL,
                                      facts: [ { about: "product", said: "It builds #{about}.", sources: sources.first(1) } ])
      end
    end

    # --- Part two's steps ---

    def application(key, title) = posting(key, title).application || raise(ArgumentError, "#{title} has no application yet")

    def contact(key, name) = Company.find_by!(domain: World.company(key)[:domain]).contacts.find_by!(name: name)

    def open_item(key) = Company.find_by!(domain: World.company(key)[:domain]).review_items.open.sole

    def start!(key, title, stage, note) = Pipeline.start!(posting(key, title), stage: stage, note: note)

    # `day`: when it happened, when the operator moves it later.
    def move!(key, title, stage, note = nil, day: Date.current) = Pipeline.move!(application(key, title), stage, on: day, note: note)

    # A contact at a company, saved by the operator on the pages or by the AI assistant through MCP (as Story has it),
    # linked to the application for the role `for_role` when one is given.
    def contact!(key, name, for_role: nil)
      company = Company.find_by!(domain: World.company(key)[:domain])
      given = Story::CONTACTS.fetch(key).find { |each| each[:name] == name }
      linked = application(key, for_role) if for_role
      return Contacts.save!(company, given.except(:by), application: linked) unless given[:by] == :assistant

      as_assistant("save_contact", "contacts:write") do
        Contacts.save!(company, given.except(:by), application: linked, actor: ASSISTANT, reasoning: "Saved through MCP.")
      end
    end

    # Something that happened, logged by the operator, or by the AI assistant on their word; `day` when it happened.
    def log!(key, title, kind, summary, with: nil, by: :operator, day: Date.current)
      applied = application(key, title)
      person = contact(key, with) if with
      return Pipeline.log!(applied, kind: kind, summary: summary, on: day, contact: person) unless by == :assistant

      as_assistant("log_activity", "activities:write") do
        Pipeline.log!(applied, kind: kind, summary: summary, on: day, contact: person, actor: ASSISTANT, reasoning: "Logged through MCP.")
      end
    end

    def assistant_note!(key, title, note:, reason:, pay: nil)
      as_assistant("save_application_notes", "applications:note") do
        Pipeline.add_note!(application(key, title), note: note, comp_expectation: pay, reason: reason, actor: ASSISTANT)
      end
    end

    # A draft or a review by the in-app drafter, asked for on the application's page and written by the check job.
    def drafter!(key, title, command, kind: nil)
      applied = application(key, title)
      perform!(command == "draft" ? CheckRun.start_draft!(applied, kind: kind) : CheckRun.start_review!(applied), command)
    end

    def recommend!(key, decision:, confidence:, reasoning:, checked:, url: nil)
      as_assistant("save_recommendation", "review:recommend") do
        ReviewRecommendations.save!(open_item(key), decision:, confidence:, reasoning:, url:, checked:, reported_model: MODEL)
      end
    end

    # An application's materials as the AI assistant reads them (get_application_materials): the resume, and the
    # background with the lines of the links that apply to the role, numbered as the app numbers them.
    def materials(applied)
      description = applied.posting.role_descriptions.newest_first.first
      [ @profile.resumes.newest_first.first, ProfileLinks.reading(Backgrounds.newest(@profile), @profile, description) ]
    end

    # The resume's lines holding each of `words`, by number.
    def resume_lines(resume, words) = Array(words).flat_map { |each| Worker::Reading.new(resume.text, nil).resume(each).pluck(:line) }

    # The line holding `words` among those of the background (and links) a reader of `part` may cite, by number.
    def background_lines(background, words, part)
      return [] unless words

      citable = background.citable(part)
      found = background.numbered_lines.find { |_, line, of| citable.include?(of) && line.downcase.include?(words.downcase) } or
        raise ArgumentError, "the demo's background has no line holding #{words.inspect} to cite"
      [ found.first ]
    end

    # Points citing their lines ([{ key, lines, background_lines }]), and whether one cites a line of the links.
    def cited(items, key, resume, background, part)
      points = items.map do |said, from|
        { key => said, lines: resume_lines(resume, from[:resume]), background_lines: background_lines(background, from[:background], part) }
      end
      links = background.numbered_lines.select { |line| line[2] == Background::LINKS }.map(&:first)
      [ points, points.any? { |point| point[:background_lines].intersect?(links) } ]
    end

    # A letter or an outreach note by the AI assistant, which reads what the operator is looking for, for motivation.
    def assistant_draft!(key, title, kind:, body:, lines:, subject: nil, contact: nil, revises: nil, note: nil)
      applied = application(key, title)
      resume, background = materials(applied)
      as_assistant("save_draft", "drafts:write") do
        Drafts.save!(applied, kind: kind, language: "English", body: body, resume_version: resume.version, subject: subject, contact: contact,
                              lines_drawn_on: lines.map { |words, answers| { line: resume_lines(resume, words).first, answers: answers } },
                              note: note, revises: revises&.id, reported_model: MODEL, actor: ASSISTANT, background_version: background.version)
      end
    end

    def assistant_tailored!(key, title)
      applied = application(key, title)
      resume, background = materials(applied)
      tailored = Story::TAILORED.fetch(key)
      changes, links = cited(tailored[:changes], :change, resume, background, "not_on_resume")
      as_assistant("save_draft", "drafts:write") do
        Drafts.save!(applied, kind: "tailored_resume", language: "English", body: tailored[:body], resume_version: resume.version,
                              changes: changes, gaps: tailored[:gaps].map { |asks, said| { asks: asks, note: said } }, reported_model: MODEL,
                              actor: ASSISTANT, background_version: background.version, links_version: (background.links_version if links))
      end
    end

    def assistant_review!(key, title)
      applied = application(key, title)
      resume, background = materials(applied)
      written = Story::REVIEWS.fetch([ key, title ])
      strengths, links = cited(written[:strengths], :point, resume, background, "not_on_resume")
      suggestions, links_too = cited(written[:suggestions], :change, resume, background, "not_on_resume")
      as_assistant("save_resume_review", "resume_reviews:write") do
        ResumeReviews.save!(applied, language: "English", resume_version: resume.version, strengths: strengths, suggestions: suggestions,
                                     gaps: written[:gaps].map { |asks, said| { asks: asks, note: said } }, note: written[:note],
                                     reported_model: MODEL, actor: ASSISTANT, background_version: background.version,
                                     links_version: (background.links_version if links || links_too))
      end
    end

    # A page the free check left, opened by the app for the AI assistant (read_careers_page) and its roles listed by the
    # assistant against it (save_page_listings), then checked free from that read.
    def read_page!(key)
      world = World.company(key)
      company = Company.find_by!(domain: world[:domain])
      waiting = Verifier::PagesToRead.list.find { |page| page.company == company } or
        raise ArgumentError, "#{company.name}'s page isn't waiting to be read"
      opened = Verifier::PageRenders.open!(PageCheck.find(waiting.page_check_id), issued_by: ASSISTANT, worker: Worker.new("read", free: true))
      render = opened.render or raise ArgumentError, "#{company.name}'s page didn't open: #{opened.reason}"
      listings = world[:roles].select { |role| World.listed?(role) }.map do |role|
        { title: role[:title], location: role[:location], link: render.links.index { |_, href| href == World.role_url(world, role) } + 1,
          work_mode: role[:mode], department: "Sales", employment_type: "full_time" }
      end
      run = as_assistant("save_page_listings", "page_reads:write") do
        Verifier::AssistantReads.save!(render, listings: listings, page: { shows_job_listings: true }, reported_model: MODEL,
                                               notes: "Each role as the page lists it, with its own link.")
        Verifier::AssistantReads.recheck!(company)
      end
      perform!(run, "verify", free: true) if run
    end

    def said
      counts = { companies: Company.count, roles: Posting.count, tracked: Posting.where(tracking: "tracked").count,
                 checks: PageCheck.count, fits: FitScore.count, "company reviews": CompanyReview.count,
                 applications: Application.count, contacts: Contact.count, activities: Activity.count, drafts: Draft.count,
                 "resume reviews": ResumeReview.count, "review questions": ReviewItem.count, events: AuditEvent.count,
                 "refused writes": AuditEvent.where(action: "denied").count, credentials: AgentCredential.count }
      "The demo's record is made: #{counts.map { |what, count| "#{count} #{count == 1 ? what.to_s.singularize : what}" }.join(', ')}."
    end
  end
end
