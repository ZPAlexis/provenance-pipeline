# The permission model (1.3), as code: who may write what, checked at every save.
#
# Every create, update and destroy passes `check!` (ApplicationRecord's
# callbacks). While an agent acts, it does so under a credential issued for its
# run (`run`) with exactly the scopes that run needs, and each write must be one
# a scope's rules allow: that model, that action, those attributes, in that
# state. The review queue's bookkeeping acts under a grant fixed in code
# (`as_system`). A write no rule allows is refused, and the refusal is recorded
# as a "denied" audit event that outlives the rollback of the write it stopped.
#
# Nobody acting means the operator: their writes are unchecked, since the app
# is local and single-user, with no login. What no scope grants is theirs
# alone (HUMAN_ONLY). The audit log is append-only for everyone, and an event
# in an agent's name needs that agent's credential.
module Authority
  class Denied < ActiveRecord::ActiveRecordError; end

  # One kind of write a scope allows: to a model, by action, of these attributes
  # (any, less `except`), when `only_if` holds for the record as it would be saved.
  Rule = Data.define(:model, :actions, :attributes, :except, :only_if) do
    def initialize(model:, actions:, attributes: :all, except: [], only_if: nil)
      super(model: model, actions: actions, attributes: attributes, except: except, only_if: only_if)
    end

    def allows?(record, action, changed)
      model == record.class.name && actions.include?(action) && !changed.intersect?(except) &&
        (attributes == :all || (changed - attributes).empty?) && (only_if.nil? || only_if.call(record))
    end
  end

  COMPANY_ENRICHMENT = %w[careers_page_url ats_type resolution_status resolution_method resolution_confidence
                          resolution_candidate_url resolution_failure resolved_at kind_suggestion kind_evidence
                          board_vendor board_token board_overlap board_evidence board_confirmed_at].freeze
  VERDICT = %w[verification_state roles_listed_count work_mode last_checked_at job_url].freeze
  # A suggestion, and one still: a new record's stored value is its column default, so it is not asked.
  SUGGESTED = ->(posting) { posting.tracking == "suggested" && (posting.new_record? || posting.tracking_in_database == "suggested") }
  # A role the operator's own client adds on their word (4a step 4): tracked, its title given, at a company they
  # track, and never checked.
  # Since 4g a role added by its link on its ATS board may wait for its title: its first check reads it from the
  # board's API, free.
  ADDED = lambda do |posting|
    posting.tracking == "tracked" && posting.company&.tracking == "tracked" &&
      (!posting.title_pending? || Verifier::Capture.board(posting.job_url.to_s).present?) &&
      posting.verification_state == "pending" && posting.last_checked_at.nil?
  end
  # A company the operator's own client adds by its link on their word (4g): tracked, never a proposal, never watched
  # by it at once (its page is the one to try first, or one they give, below).
  ADDED_COMPANY = ->(company) { company.tracked? && company.proposal.nil? && company.resolution_status.nil? }
  # A company with no page watched, nor one found waiting for the operator: where a page to try first may be set.
  UNWATCHED = ->(company) { company.resolution_status_in_database.in?([ nil, "failed" ]) }
  # A careers page the operator gives the client for a company (4g, decision 2), watched as given, on their word: set as
  # by hand (confirmed), and never in place of one watched.
  GIVEN_PAGE = %w[careers_page_url ats_type resolution_status resolution_method resolution_confidence resolution_candidate_url
                  resolution_failure resolved_at].freeze
  GIVEN = lambda do |company|
    company.tracked? && company.resolution_status_in_database != "resolved" && company.resolution_status == "resolved" &&
      company.resolution_method == "manual" && company.resolution_confidence == "confirmed"
  end
  # The free check after the client adds a role or a company by its link (4g, decision 4): no AI anywhere, no ceiling,
  # asked for by it, of a role or company the operator tracks.
  CHECK_AFTER_ADDING = lambda do |run|
    run.kind.in?(%w[role company]) && run.request == { "mode" => "free", "after" => "adding" } && run.ceiling_usd.to_d.zero? &&
      run.requested_by == "agent:assistant" && run.status == "queued" && run.company&.tracked? &&
      (run.kind == "company" || run.posting&.tracking == "tracked")
  end
  # A company the operator's own client proposes (4b): suggested, with why, and still a proposal when its why is
  # refreshed.
  PROPOSED = ->(company) { company.suggested? && company.proposal.present? && (company.new_record? || company.tracking_in_database == "suggested") }
  # The free read of a proposal's board, started when the client tracks it on the operator's word (4b), as the
  # operator's own Track starts it: a company read, no ceiling (the worker runs with no API key), no verdict.
  BOARD_READ = lambda do |run|
    run.kind == "company" && run.request == { "read" => "board" } && run.ceiling_usd.to_d.zero? &&
      run.requested_by == "agent:assistant" && run.status == "queued" && run.company&.tracked?
  end
  # What a careers page lists, as the operator's own AI assistant read it from a page the app opened for it (4f step 4):
  # evidence of its own, never the verifier's observation.
  READ_BY_ASSISTANT = ->(check) { check.purpose == "reading" && check.read_via == "assistant" && check.outcome == "ok" }
  # The free check that records the verdicts from a read the assistant just saved (4f step 4): a company's check, no
  # AI anywhere (a free check, no ceiling), asked for by the assistant, at a company the operator tracks.
  RECHECK = lambda do |run|
    run.kind == "company" && run.request == { "mode" => "free", "after" => "reading" } && run.ceiling_usd.to_d.zero? &&
      run.requested_by == "agent:assistant" && run.status == "queued" && run.company&.tracked?
  end
  # An application's notes as the operator's own client may leave them (4f): beginning with what was there, so a note is
  # only ever added after it, never in its place. Notes left as they were pass (the pay expectation alone set).
  NOTES_GROW = ->(application) { application.notes.to_s.start_with?(application.notes_in_database.to_s) }
  # A draft as the drafter wrote it: not approved, and not edited (Stage 2c).
  AS_WRITTEN = lambda do |draft|
    draft.status == "draft" && draft.approved_at.nil? && draft.edited_at.nil? && !draft.edited?
  end

  # What each scope lets its holder write. Reads are not scoped: the pages and commands are the operator's, and every
  # MCP read tool runs inside a read-only transaction.
  SCOPES = {
    "companies:enrich" => {
      about: "A company's careers page and how it was found, its free board, and a suggested kind; never its name, " \
             "domain, or kind.",
      rules: [ Rule.new(model: "Company", actions: %i[update], attributes: COMPANY_ENRICHMENT) ]
    },
    "postings:verify" => {
      about: "A role's verdict, what its check observed, and its own page at the employer; its title and location " \
             "only while its title is pending. Never its tracking.",
      rules: [
        Rule.new(model: "Posting", actions: %i[update], attributes: VERDICT),
        Rule.new(model: "Posting", actions: %i[update], attributes: VERDICT + %w[role_title location],
                 only_if: ->(posting) { posting.role_title_in_database == Posting::TITLE_PENDING })
      ]
    },
    "evidence:write" => {
      about: "Page checks, LLM calls, roles' descriptions, (4d) the pages the operator's own links show, and (4f) a " \
             "careers page rendered for their AI assistant to read: what was read, how, and what it cost.",
      rules: [
        Rule.new(model: "PageCheck", actions: %i[create]),
        Rule.new(model: "PageCheck", actions: %i[update], attributes: %w[matches complete]),
        Rule.new(model: "LlmCall", actions: %i[create]),
        Rule.new(model: "RoleDescription", actions: %i[create]),
        Rule.new(model: "RoleDescription", actions: %i[update], attributes: %w[last_read_at]),
        Rule.new(model: "LinkPage", actions: %i[create]),
        Rule.new(model: "PageRender", actions: %i[create]),
        Rule.new(model: "LinkPage", actions: %i[update], attributes: %w[last_read_at]),
        # What a read of a link found, never the link itself: its label and address are the operator's alone.
        Rule.new(model: "ProfileLink", actions: %i[update], attributes: %w[read_at read_outcome read_reason read_skipped])
      ]
    },
    "postings:suggest" => {
      about: "Propose a role at a company the operator tracks, bring its reasons up to date, or withdraw it, only while " \
             "it is a suggestion the operator hasn't acted on.",
      rules: [
        Rule.new(model: "Posting", actions: %i[create], only_if: ->(posting) { SUGGESTED.call(posting) && posting.company&.tracked? }),
        Rule.new(model: "Posting", actions: %i[update], attributes: %w[fit], only_if: SUGGESTED),
        Rule.new(model: "Posting", actions: %i[destroy], only_if: ->(posting) { posting.tracking_in_database == "suggested" })
      ]
    },
    "companies:import" => {
      about: "Companies from a Clay export: created, and their research added; never their name, domain, or kind once on " \
             "record, nor whether the operator tracks them.",
      rules: [
        Rule.new(model: "Company", actions: %i[create], except: %w[tracking proposal]),
        Rule.new(model: "Company", actions: %i[update], except: %w[name domain kind tracking proposal])
      ]
    },
    "companies:suggest" => {
      about: "Propose a company that may fit the operator, as their own AI assistant: added as suggested, with its name, " \
             "domain and why (where it was found, and what the app's own free read of its board saw), never tracked and " \
             "never with a careers page; its why refreshed while it is still a proposal. Only the operator, or the " \
             "client on their word, tracks one.",
      rules: [
        Rule.new(model: "Company", actions: %i[create], attributes: %w[name domain tracking proposal], only_if: PROPOSED),
        Rule.new(model: "Company", actions: %i[update], attributes: %w[proposal], only_if: PROPOSED)
      ]
    },
    "postings:import" => {
      about: "Roles from a Clay export, with their research; never their tracking.",
      rules: [
        Rule.new(model: "Posting", actions: %i[create], except: %w[tracking]),
        Rule.new(model: "Posting", actions: %i[update], except: %w[tracking company_id])
      ]
    },
    "drafts:write" => {
      about: "Write a new draft for the operator to edit and approve, and record the LLM call that wrote it. Never edit, " \
             "approve, or send one.",
      rules: [
        Rule.new(model: "Draft", actions: %i[create], only_if: AS_WRITTEN),
        Rule.new(model: "LlmCall", actions: %i[create], only_if: ->(call) { call.purpose == "draft" })
      ]
    },
    "resume_reviews:write" => {
      about: "Save a review of the resume against an application's role, for the operator to read, and the LLM call that " \
             "wrote it. Never edit or delete one.",
      rules: [
        Rule.new(model: "ResumeReview", actions: %i[create]),
        Rule.new(model: "LlmCall", actions: %i[create], only_if: ->(call) { call.purpose == "review" })
      ]
    },
    "fit:write" => {
      about: "Save how well a role fits the resume, weighed from its own description, and the LLM call that weighed it. " \
             "Never track, dismiss or touch a role, nor edit or delete a score.",
      rules: [
        Rule.new(model: "FitScore", actions: %i[create]),
        Rule.new(model: "LlmCall", actions: %i[create], only_if: ->(call) { call.purpose == "fit" })
      ]
    },
    "contacts:write" => {
      about: "Add a contact at a company, update one, or link one to an application at its company. Never delete one, " \
             "nor move it to another company.",
      rules: [
        Rule.new(model: "Contact", actions: %i[create]),
        Rule.new(model: "Contact", actions: %i[update], except: %w[company_id]),
        Rule.new(model: "ApplicationContact", actions: %i[create])
      ]
    },
    "activities:write" => {
      about: "Log an activity on an application, as the activity logger: what happened, when, and with whom. Never an " \
             "application's stage, nor an activity edited or deleted.",
      rules: [
        Rule.new(model: "Activity", actions: %i[create], only_if: ->(activity) { activity.logged_by == "agent:assistant" }),
        Rule.new(model: "ApplicationContact", actions: %i[create]) # the contact an activity names, linked to its application
      ]
    },
    # 4b: what the operator wants of a company, saved on their word; never the rest of the profile, nor the resume.
    "company_preferences:write" => {
      about: "On the operator's word: save what they want of a company (what they want and avoid, in their words, and " \
             "the stages, sizes, business models, industries and words to avoid), recorded as the client's with a fixed " \
             "reason. Never the titles, places, levels, work modes or excluded words of the roles they look for, nor " \
             "the resume.",
      rules: [ Rule.new(model: "SearchProfile", actions: %i[update], attributes: SearchProfile::COMPANY_PREFERENCES) ]
    },
    # 4b: how well a company fits those preferences, as the operator's own client researched it.
    "company_reviews:write" => {
      about: "Save a review of how well a company fits the operator's company preferences, as their own AI assistant " \
             "researched it: a score and why, the facts found with their sources, one line per preference. Never edit " \
             "or delete one.",
      rules: [ Rule.new(model: "CompanyReview", actions: %i[create], only_if: ->(review) { review.written_by == "agent:assistant" }) ]
    },
    # 4f: what a careers page lists, as the operator's own client read it, and the free check that records the verdicts.
    "page_reads:write" => {
      about: "Save what a careers page lists, as the operator's own AI assistant read it from a page the app opened for " \
             "it (its roles, each role's link by number, what the page says of its list), checked against that page: " \
             "evidence, never a verdict; and start the free check that has the app's own matching record the verdicts " \
             "from it. Never a check that could spend API credit.",
      rules: [
        Rule.new(model: "PageCheck", actions: %i[create], only_if: READ_BY_ASSISTANT),
        Rule.new(model: "CheckRun", actions: %i[create], only_if: RECHECK)
      ]
    },
    # 4f: an application's notes and pay expectation, on the operator's word: a note added after theirs, never in its
    # place; the pay expectation set, or replaced, when they say. An application's stage stays theirs alone.
    "applications:note" => {
      about: "On the operator's word, with their reason: add a dated note after an application's notes, never in place " \
             "of what is there, and set its pay expectation, replacing the one before. Never its stage, nor anything " \
             "else of an application.",
      rules: [ Rule.new(model: "Application", actions: %i[update], attributes: %w[notes comp_expectation], only_if: NOTES_GROW) ]
    },
    "watchlist:curate" => {
      about: "On the operator's word, with their reason: track or archive a role or a company, add a role to a company " \
             "they track (tracked, its title given, never checked), or change a role's own page at the employer; and, on " \
             "tracking a company proposed to them, start the free read of the board it was proposed with. Since 4g, add " \
             "a company or a role by its link: the company tracked, named as the link names it, with a page to try " \
             "first or a careers page the operator gives (watched as given, never in place of one watched), its " \
             "website as its domain where it has none, a role waiting for its title on its ATS board, the free read of " \
             "the board the link is on, and the free check after adding. Never a verdict, a company's name or kind, a " \
             "careers page the operator didn't give, nor anything of an application.",
      rules: [
        Rule.new(model: "Company", actions: %i[update], attributes: %w[tracking]),
        # 4g: a company added by its link, its page to try first, its website, a careers page the operator gives.
        Rule.new(model: "Company", actions: %i[create], attributes: %w[name domain careers_page_url], only_if: ADDED_COMPANY),
        Rule.new(model: "Company", actions: %i[update], attributes: %w[careers_page_url], only_if: UNWATCHED),
        Rule.new(model: "Company", actions: %i[update], attributes: %w[domain], only_if: ->(company) { company.domain_in_database.blank? }),
        Rule.new(model: "Company", actions: %i[update], attributes: GIVEN_PAGE, only_if: GIVEN),
        # Where a role was found is only ever filled in, never changed.
        Rule.new(model: "Posting", actions: %i[update], attributes: %w[tracking job_url posting_url],
                 only_if: ->(posting) { !posting.posting_url_changed? || posting.posting_url_in_database.nil? }),
        Rule.new(model: "Posting", actions: %i[create], attributes: %w[company_id role_title location job_url posting_url tracking],
                 only_if: ADDED),
        Rule.new(model: "CheckRun", actions: %i[create], only_if: BOARD_READ),
        Rule.new(model: "CheckRun", actions: %i[create], only_if: CHECK_AFTER_ADDING)
      ]
    },
    "review:recommend" => {
      about: "Recommend a decision on an open review item: one of its own actions, with what was checked and why, kept " \
             "on the item for the operator to accept or not. Never decide one, nor make the write it recommends.",
      rules: [
        Rule.new(model: "ReviewItem", actions: %i[update], attributes: %w[recommendation],
                 only_if: ->(item) { item.status == "open" && item.status_in_database == "open" })
      ]
    },
    "review:keep" => {
      about: "Review items kept in step with the record: raised, restated, and closed when what was seen resolves. " \
             "Never decided.",
      rules: [
        Rule.new(model: "ReviewItem", actions: %i[create], only_if: ->(item) { item.status == "open" && item.decision.nil? }),
        Rule.new(model: "ReviewItem", actions: %i[update], attributes: %w[evidence], only_if: ->(item) { item.status == "open" }),
        Rule.new(model: "ReviewItem", actions: %i[update], attributes: %w[status decision decided_by decided_at note],
                 only_if: ->(item) { item.status_in_database == "open" && item.status == "done" && item.decision == "resolved" })
      ]
    }
  }.freeze

  # The agents, and the most any of their runs' credentials may hold.
  AGENTS = {
    "agent:verifier" => { about: "Finds each watched company's careers page, reads it in full, and records whether each role " \
                                 "on record is still listed.", scopes: %w[companies:enrich postings:verify evidence:write] },
    "agent:suggester" => { about: "Proposes the roles on watched pages that fit the search profile.", scopes: %w[postings:suggest] },
    "agent:clay_importer" => { about: "Imports Clay CSV exports, the seed data.", scopes: %w[companies:import postings:import] },
    "agent:drafter" => { about: "Drafts cover letters and outreach notes, and reviews the resume against a role, from the " \
                                "resume, the role's description and the profile, for the operator to edit, approve or read. " \
                                "Sends nothing.", scopes: %w[drafts:write resume_reviews:write] },
    "agent:fit_scorer" => { about: "Weighs roles against the resume, from each role's own description, with a score from 0 to " \
                                   "100 and why, for the operator to rank roles by. Tracks, dismisses and sends nothing.",
                            scopes: %w[fit:write] },
    "agent:assistant" => { about: "Saves what the operator's own AI assistant writes through the MCP server (drafts, reviews, " \
                                  "contacts, activities, the roles and companies it proposes, the fit it weighs, its reviews " \
                                  "of companies, the company preferences it is told, what it recommends on the review " \
                                  "queue, and what the careers pages it reads list), and curates the watch list on the operator's word (tracks " \
                                  "or archives roles and companies, adds a role, changes a role's own page) and, on their word " \
                                  "too, adds to an application's notes and sets its pay expectation, one credential per call " \
                                  "holding only that tool's scopes. Decides, approves, deletes, moves a stage, and sends nothing.",
                           scopes: %w[drafts:write resume_reviews:write contacts:write activities:write postings:suggest fit:write
                                      review:recommend watchlist:curate companies:suggest company_reviews:write
                                      company_preferences:write applications:note page_reads:write] }
  }.freeze

  # Bookkeeping worked out from the record, not an agent's judgment: a grant fixed in code, never a token.
  Grant = Data.define(:actor, :scopes, :about) do
    def credential = nil
    def refusal = nil
  end
  SYSTEM = {
    "system:review_queue" => Grant.new(actor: "system:review_queue", scopes: %w[review:keep],
                                       about: "Keeps the review queue in step with the record.")
  }.freeze

  # What no scope grants: the operator's alone, whatever an agent holds.
  HUMAN_ONLY = [
    "Start an application, or move one between stages", "Edit or approve a draft", "Decide a review item",
    "Edit the search profile (its company preferences aside, which the operator's own client may save on their word), the resume, " \
    "or the background information and its links",
    # Since 4f a free check may be asked for by the operator's own AI assistant: the one that records the verdicts from
    # a page it read, with no AI anywhere in it. One that could spend stays the operator's alone.
    "Ask for a check that spends API credit", "Name a company or set its kind",
    "Delete a contact", "Issue or revoke a credential"
  ].freeze

  BATCH = 4.hours # a run over many companies
  ONE = 1.hour # a run over one role or company
  IGNORED = %w[id created_at updated_at].freeze

  module_function

  # Issues `actor` a credential with `scopes` for one run, presents it for the
  # block, and revokes it when the run ends. Only the operator issues one.
  def run(actor, scopes:, purpose:, ttl: ONE, issued_by: AuditEvent::OPERATOR, &block)
    deny!(Current.principal, "an agent can't issue a credential") if Current.principal
    credential, token = AgentCredential.issue!(actor: actor, scopes: scopes, purpose: purpose, ttl: ttl, issued_by: issued_by)
    presenting(token, &block)
  ensure
    credential&.revoke!
  end

  # Acts for the block as whoever the token was issued to, if it can be used now.
  def presenting(token)
    credential = AgentCredential.authenticate(token)
    why = credential ? credential.refusal : "no credential was issued with that token"
    deny!(credential, why, actor: credential&.actor || "unknown") if why
    Current.set(principal: credential) { yield credential }
  end

  # Acts for the block under a system grant, whoever acts around it.
  def as_system(actor, &block) = Current.set(principal: SYSTEM.fetch(actor), &block)

  # An agent service's first line: it writes only under its own agent's credential.
  def require_agent!(actor)
    principal = Current.principal
    return principal if principal.is_a?(AgentCredential) && principal.actor == actor

    deny!(principal, "its writes need its own credential, #{principal ? "not #{principal.actor}'s" : 'and none was presented'}",
          actor: actor)
  end

  # The credential behind the writes being made now, if an agent is making them.
  def credential = Current.principal&.credential

  # Seeds history the guard would refuse (an agent's past events) in specs; never in the app.
  def unchecked(&block)
    raise ArgumentError, "Authority.unchecked seeds history in tests only" unless Rails.env.test?

    Current.set(unchecked: true, &block)
  end

  # The guard every write passes (ApplicationRecord). Raises Denied for a write no rule allows.
  def check!(record, action)
    return if Current.unchecked

    principal = Current.principal
    return check_event!(record, action, principal) if record.is_a?(AuditEvent)
    return if principal.nil? # the operator: unchecked (local and single-user, no login)

    changed = action == :destroy ? [] : record.changes_to_save.keys - IGNORED
    why = principal.refusal || refusal(principal, record, action, changed)
    deny!(principal, why, target: record, attempted: attempted(record, action, changed)) if why
  end

  def refusal(principal, record, action, changed)
    rules = principal.scopes.flat_map { |scope| SCOPES.fetch(scope)[:rules] }
    return if rules.any? { |rule| rule.allows?(record, action, changed) }

    what = record.class.model_name.human.downcase
    what = "#{what.match?(/\A[aeiou]/) ? 'an' : 'a'} #{what}"
    "may not #{action} #{what}#{" (#{changed.sort.join(', ')})" if changed.any?} with #{principal.scopes.join(', ')}"
  end

  # The log is append-only, and an event in an agent's (or the queue's) name needs its credential (or grant).
  def check_event!(event, action, principal)
    if action != :create
      deny!(principal, "the audit log is append-only: an event is never changed or deleted", target: event.target)
    elsif principal.nil? ? !event.actor.to_s.start_with?("human:") : event.actor != principal.actor
      deny!(principal, "an event in #{event.actor}'s name needs #{event.actor}'s credential" \
                       "#{principal ? ", not #{principal.actor}'s" : ', and none was presented'}",
            target: event.target, attempted: { "action" => event.action })
    elsif (why = principal&.refusal)
      deny!(principal, why, target: event.target)
    end
  end

  # What a refused write tried, short: long text cut, structured values named by size.
  def attempted(record, action, changed)
    return { "destroy" => record.class.name } if action == :destroy

    changed.index_with do |attribute|
      record.changes_to_save[attribute].map do |value|
        case value
        when String then value.truncate(200)
        when Hash, Array then "(#{value.size} #{value.is_a?(Hash) ? 'keys' : 'items'})"
        else value
        end
      end
    end
  end

  # Records the refusal, then raises it. The record is written once the write's
  # transaction is over, committed or rolled back, so the rollback of the write
  # it stopped never takes the refusal with it.
  def deny!(principal, reason, actor: nil, target: nil, attempted: {})
    actor ||= principal&.actor || AuditEvent::OPERATOR
    keep(actor: actor, action: "denied", target: (target if target&.persisted?), changes_made: attempted,
         reasoning: "Denied: #{reason}.", credential_id: principal&.credential&.id)
    raise Denied, "#{actor}: #{reason}"
  end

  def keep(event)
    done = false
    write = lambda do
      next if done

      if app_transaction?
        defer(write) # an outer transaction is still open: wait for it too
      else
        done = true
        Current.set(unchecked: true) { AuditEvent.create!(**event, occurred_at: Time.current) }
      end
    end
    app_transaction? ? defer(write) : write.call
  end

  def defer(write)
    transaction = ApplicationRecord.current_transaction
    transaction.after_commit(&write)
    transaction.after_rollback(&write)
  end

  # Inside a transaction the app opened (a test's own wrapping transaction never joins).
  def app_transaction? = ApplicationRecord.with_connection { |connection| connection.current_transaction.joinable? }

  private_class_method :refusal, :check_event!, :attempted, :deny!, :keep, :defer, :app_transaction?
end
