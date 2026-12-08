require "active_support/testing/time_helpers"

module Demo
  # Writes the demo's made-up search day by day, over the two months before today, through the app's own write paths:
  # the operator's pages' services, the verifier's checks run by the check job from Demo::Worker's made-up pages, the
  # fit scorer, and the AI assistant's saves, each under a credential for that one call as the MCP server issues them.
  # So the audit log, the credentials, the costs and the badges are the app's own. Each step runs at its own minute
  # on the seed's clock (time travel, in this process alone), so the record reads in the order it happened.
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
    end

    def build!
      World.today = @today
      profile!
      companies!
      first_fits!
      background!
      more_companies!
      fits_and_reviews!
      checks_over_time!
      proposals!
      said
    ensure
      World.today = nil
    end

    private

    # --- The clock ---

    # The block run on the day `days` before today, at its own minute (from 9:00 UTC): one step after another.
    def on(days, &block)
      minute = (@minutes[days] += 7)
      at = (@today - days).in_time_zone("UTC").change(hour: 9) + minute.minutes
      travel_to(at, &block)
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
    def weigh!(postings)
      run = CheckRun.create!(kind: "fit", company: (postings.first.company if postings.one?), posting: (postings.first if postings.one?),
                             requested_by: OPERATOR, ceiling_usd: (FitScores.estimate * postings.size).round(4),
                             request: { "posting_ids" => postings.map(&:id) })
      perform!(run, "fit")
    end

    def perform!(run, name, free: false)
      CheckNowJob.perform_now(run, worker: Worker.new(name, free:))
      run.reload.tap { |done| raise "the demo's #{run.kind} run failed: #{done.error}" if done.status == "failed" && !free }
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
      on(39) { describe!(posting(:contoso, "Pre-Sales Engineer")) }
      on(38) { assistant_fit!(:contoso, "Pre-Sales Engineer") }
      on(30) { CompanyPreferences.save!(@profile, World::PREFERENCES_LATER) }
      %i[acme contoso litware].each { |key| on(29) { review!(key) } }
      on(29) { assistant_fit!(:contoso, "Solutions Consultant") }
      on(21) { check_all! }
      on(18) { check!(Company.find_by!(domain: "northwind.example")) }
      on(18) { track!(:northwind, "Solutions Architect, Enterprise", "Remote, and enterprise: worth weighing.") }
      on(18) { describe!(posting(:northwind, "Solutions Architect, Enterprise")) }
      on(17) { assistant_fit!(:northwind, "Solutions Architect, Enterprise") }
      on(7) { check_all!(free: true) }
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

    def said
      counts = { companies: Company.count, roles: Posting.count, tracked: Posting.where(tracking: "tracked").count,
                 checks: PageCheck.count, fits: FitScore.count, reviews: CompanyReview.count, events: AuditEvent.count,
                 credentials: AgentCredential.count }
      "The demo's record is made: #{counts.map { |what, count| "#{count} #{what}" }.join(', ')}."
    end
  end
end
