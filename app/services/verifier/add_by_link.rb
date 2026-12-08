module Verifier
  # Adding a company, or a role and its company with it, by a link, as the operator's own AI assistant on their word
  # (4g): through the same write path as the pages' Add by link (Capture), each write recorded as the assistant's with
  # the operator's reason, under its credential's `watchlist:curate` (the caller's). Then what follows, free, asked for
  # by the assistant and run by the verifier under its own credential:
  # - a company added by a link on its ATS board has that board read, free, and the verifier says whose it is: watched
  #   when it is the company's own, held for the operator to confirm when nothing ties it to the company (4b's read);
  # - a role is checked at once, free, its own page first (its ATS's API, or the page showing it), then its company's
  #   page when one is watched (decision 4); a company the operator gave a careers page for has its roles read, free.
  # Nothing here spends API credit: the runs are free checks, and the fits are the client's, on their subscription.
  module AddByLink
    ACTOR = AuditEvent::ASSISTANT
    SCOPES = %w[watchlist:curate].freeze
    # The free check after adding (Authority::CHECK_AFTER_ADDING).
    AFTER = { "mode" => "free", "after" => "adding" }.freeze

    # What was added or found, what it said, and the runs it asked for, queued and not started (`run!` runs them).
    Added = Data.define(:company, :posting, :note, :runs)

    module_function

    # A company by its domain, careers page or ATS board, tracked; `page` a careers page the operator gave, watched as
    # given unless one is watched already (decision 2). Under the assistant's credential.
    def company!(link, reason:, name: nil, page: nil, track_again: false)
      reason!(reason)
      started = Time.current
      ApplicationRecord.transaction do
        added = Capture.company!(link, name:, page:, actor: ACTOR, note: reason, track_again:)
        company = added.company.reload
        # Its roles read only when this call changed it: added, tracked again, or watched at the page given.
        changed = added.created || added.tracked_again || (company.resolved_at.present? && company.resolved_at >= started)
        Added.new(company:, posting: nil, note: added.note, runs: changed ? runs!(company) : [])
      end
    end

    # A role by its own page (or its ATS posting), tracked, its company found or added with it. Its title as the
    # operator gives it, or, on an ATS board, read from the board's API by its first check. Under the assistant's
    # credential.
    def role!(link, reason:, title: nil, website: nil, company_name: nil, found_at: nil, track_again: false)
      reason!(reason)
      if title.to_s.strip.empty? && !Capture.board(Capture.parse(link, role: true).url)
        raise ArgumentError, "give its title, as its page shows it: only a role on an ATS board has its title read for it, free"
      end

      ApplicationRecord.transaction do
        placed = Capture.role!(link:, title:, website:, company_name:, source: found_at, note: reason, check: true,
                               actor: ACTOR, track_again:)
        posting = placed.posting.reload
        Added.new(company: posting.company, posting:, note: placed.note, runs: runs!(posting.company, posting))
      end
    end

    # Outside the assistant's credential: each run in turn (the board read before the check, which needs the board),
    # as the verifier, as the pages' background job runs them. Returns the runs as they ended. `worker`: the demo's
    # stand-in (5b), as the job takes it.
    def run!(added, worker: nil)
      added.runs.each { |run| CheckNowJob.perform_now(run, **(worker ? { worker: worker } : {})) }
      added.runs.map(&:reload)
    end

    def reason!(reason)
      raise ArgumentError, "give the operator's reason: it goes on the record" if reason.to_s.strip.empty?
    end

    # The free runs to ask for, queued as the assistant: the read of the board its link is on, while its company has no
    # page watched; then the role's check, or (a company alone) the read of a page watched. One already under way for the
    # same record is left to finish, and the next check uses what was added. The board read's own start, after a
    # proposal is tracked, finds this one queued, so nothing runs twice.
    def runs!(company, posting = nil)
      runs = []
      board = company.resolution_status != "resolved" && BoardRead.link(company)
      runs << queue!(company, kind: "company", request: { "read" => "board" }) if board
      if posting
        runs << queue!(company, kind: "role", posting:, request: AFTER)
      elsif !board && company.reload.resolution_status == "resolved"
        runs << queue!(company, kind: "company", request: AFTER)
      end
      runs.compact
    end

    def queue!(company, kind:, request:, posting: nil)
      under_way = posting ? CheckRun.where(posting:, kind: "role") : CheckRun.where(company:, kind: "company")
      return if under_way.active.exists? || CheckRun.where(kind: "all").active.exists?

      CheckRun.create!(kind:, company:, posting:, requested_by: ACTOR, ceiling_usd: 0, request:)
    end
  end
end
