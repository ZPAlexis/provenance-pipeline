module Verifier
  # The one write path for what the worker reports. Every result is checked
  # against ResultContract first; each is written whole or not at all.
  #
  # Every check becomes a PageCheck, and every LLM call an LlmCall under it:
  # the evidence, kept whatever the outcome. What a result changes on a company
  # or a posting goes through AuditEvent.record_write! as agent:verifier, with
  # the model that served the result's LLM calls as model_version.
  #
  # Verdicts, per Posting's verification contract: a verdict that changes is an
  # audited update; a check that confirms the verdict refreshes last_checked_at
  # and what it observed (counts drift) with no audit event, because the page
  # check is its provenance; an inconclusive check (no verdict) leaves the
  # posting alone, and the page check keeps why. The verifier's verdict replaces
  # an imported one; the imported label stays in the posting's enrichment and
  # history.
  class Ingest
    ACTOR = "agent:verifier".freeze
    # The matches a role's own page is learned from: its link or own page, or its title, exactly or as a variant.
    LINK_METHODS = %w[link posting_page exact variant].freeze
    # How a verdict's reasoning says its list came from a page the operator's own AI assistant read (4f), as the pages
    # find it again.
    FROM_ASSISTANT_READ = /\bFrom (?:a page|pages) your AI assistant read \(opened /

    class InvalidResult < StandardError; end

    # Only under the verifier's credential (1.3): what it may write is that credential's scopes.
    def initialize(run_id:)
      Authority.require_agent!(ACTOR)
      @run_id = run_id
    end

    # Returns the result's outcome. Raises InvalidResult, writing nothing, for
    # a result that breaks the contract or names no known company.
    def resolution(result, applied: %w[resolved candidate failed])
      errors = ResultContract.resolution_errors(result)
      raise InvalidResult, "#{result.try(:[], 'target_id') || '(no target)'}: #{errors.join('; ')}" if errors.any?

      company = Company.find_by(id: result["target_id"]) or
        raise InvalidResult, "#{result['target_id']}: no such company"

      ApplicationRecord.transaction do
        result["checks"].each { |check| record_check(company, check, purpose: "resolution") }
        apply_resolution(company, result) if applied.include?(result["outcome"])
        ReviewQueue.sync!(company)
      end
      result["outcome"]
    end

    # The board a proposal named, read when it was tracked (4b): what was read is evidence, and the company's careers
    # page is set only when the board is its own (resolved, at medium) or held for the operator to confirm. Another
    # company's board, or none, changes nothing: the company has no page yet, for Check now to find.
    def own_board(result) = resolution(result, applied: %w[resolved candidate])

    # A careers page opened for the operator's own AI assistant to read (4f): kept as evidence when it opened, for what
    # the assistant saves of it to be checked against. Returns the PageRender, or nil when the page could not be opened
    # (the result says why). Raises InvalidResult, writing nothing, for a result that breaks the contract.
    def render(result, company:, page_check: nil)
      errors = ResultContract.render_errors(result)
      raise InvalidResult, "#{result.try(:[], 'target_id') || '(no target)'}: #{errors.join('; ')}" if errors.any?
      return unless result["outcome"] == "ok"

      company.page_renders.create!(
        page_check: page_check, run_id: @run_id, url: result["url"], final_url: result["final_url"],
        http_status: result["http_status"], title: result["title"], text: result["text"],
        text_truncated: result["text_truncated"] || false, links: result["links"],
        links_truncated: result["links_truncated"] || false, content_hash: result["content_hash"],
        rendered_at: result["checked_at"]
      )
    end

    # Returns counts of what happened to the postings: written, unchanged, inconclusive.
    def verification(result)
      errors = ResultContract.verification_errors(result)
      raise InvalidResult, "#{result.try(:[], 'target_id') || '(no target)'}: #{errors.join('; ')}" if errors.any?

      company = Company.find_by(id: result["target_id"]) or
        raise InvalidResult, "#{result['target_id']}: no such company"
      postings = company.postings.where(id: result["verdicts"].pluck("posting_id")).index_by(&:id)
      strays = result["verdicts"].pluck("posting_id") - postings.keys
      raise InvalidResult, "#{result['target_id']}: postings #{strays.join(', ')} are not this company's" if strays.any?

      ApplicationRecord.transaction do
        checks = result["checks"].map { |check| record_check(company, check, purpose: "verification") }
        # 4f: the pages whose listings came from the operator's own AI assistant's read, said in each verdict's reasoning.
        @read_by_assistant = checks.filter_map { |check| check.reused_from&.source_read }.select { |read| read.read_via == "assistant" }
        record_matches(checks.first, result) if checks.any?
        tally = result["verdicts"].each_with_object(Hash.new(0)) do |verdict, counts|
          counts[apply_verdict(postings.fetch(verdict["posting_id"]), verdict, result)] += 1
        end
        ReviewQueue.sync!(company)
        tally
      end
    end

    # Returns the result's outcome. An adopted board is recorded on the company,
    # audited when it is new or a different board; one found again refreshes its
    # evidence and time quietly, as a confirmed verdict does. A board in use that
    # no longer lists the page's roles, or is gone, is dropped (audited), so
    # verification reads the page again. Nothing here came from the LLM.
    def board(result)
      errors = ResultContract.board_errors(result)
      raise InvalidResult, "#{result.try(:[], 'target_id') || '(no target)'}: #{errors.join('; ')}" if errors.any?

      company = Company.find_by(id: result["target_id"]) or
        raise InvalidResult, "#{result['target_id']}: no such company"
      previous = ([ company.board_vendor, company.board_token ].join("/") if company.board_vendor)

      case result["outcome"]
      when "adopted"
        company.assign_attributes(
          board_vendor: result.dig("board", "vendor"), board_token: result.dig("board", "board"),
          board_overlap: result["overlap"], board_evidence: result["evidence"], board_confirmed_at: Time.current
        )
      when "rejected", "none"
        company.assign_attributes(board_vendor: nil, board_token: nil, board_overlap: nil, board_evidence: nil,
                                  board_confirmed_at: nil)
      end
      return result["outcome"] unless company.changed?

      different = company.board_vendor_changed? || company.board_token_changed?
      ApplicationRecord.transaction do
        company.save!
        AuditEvent.record_write!(company, actor: ACTOR, reasoning: board_reasoning(result, previous)) if different
      end
      result["outcome"]
    end

    private

    def board_reasoning(result, previous)
      text =
        if result["outcome"] == "adopted"
          "A free board lists the same roles as the watched page: verification reads it in place of the page" \
            "#{", replacing #{previous}" if previous}. #{result['evidence']}"
        else
          "The #{previous} board no longer lists the watched page's roles: verification reads the page again. " \
            "#{result['evidence'] || 'No board was found.'}"
        end
      [ text, "Run #{@run_id}." ].join(" ")
    end

    # Each posting's outcome, on the check that read the page, with the worker's own
    # answer to "was the whole list read?" (1.4), and the near-miss call under it.
    def record_matches(page_check, result)
      page_check.update!(complete: result["complete"], matches: result["verdicts"].map do |verdict|
        verdict.slice("posting_id", "verdict", "method", "listing_index", "location_note", "reasoning")
      end)
      record_llm(page_check, result["match_llm"], called_at: page_check.checked_at) if result["match_llm"]
    end

    # Returns :written, :unchanged, or :inconclusive.
    def apply_verdict(posting, verdict, result)
      return :inconclusive if verdict["verdict"].nil?

      checked_at = Time.iso8601(result["checks"].first["checked_at"])
      posting.assign_attributes(
        verification_state: verdict["verdict"],
        roles_listed_count: (result["listing_count"] if result["outcome"] == "ok"),
        work_mode: observed_work_mode(verdict),
        last_checked_at: checked_at,
        job_url: learned_job_url(posting, verdict)
      )
      name_from_page(posting, verdict)
      # Only a verdict that changes, a role found at a new address, or a role named
      # by its page, is a change worth an audit event. The rest of what a check
      # observed (counts drift from check to check) is refreshed with it, and the
      # page check is the provenance.
      changed = posting.verification_state_changed?
      unless changed || posting.job_url_changed? || posting.role_title_changed?
        posting.save!
        return :unchanged
      end

      posting.save!
      AuditEvent.record_write!(posting, actor: ACTOR, model_version: model_version(result),
                                        reasoning: verdict_reasoning(verdict, result))
      changed ? :written : :unchanged
    end

    # The role's own page, from the listing a live verdict matched: how the next
    # check finds the role first, and how "check now" starts. Learned only from a
    # match on the title itself (or the link or page it already had), never from a
    # near-miss the LLM judged: matched by link first, a wrong link would keep a
    # closed role "still listed" for good.
    def learned_job_url(posting, verdict)
      url = verdict.dig("listing", "url")
      learn = verdict["verdict"] == "verified_live" && LINK_METHODS.include?(verdict["method"]) && ResultContract.web_url?(url)
      learn ? url : posting.job_url
    end

    # A role added without a title takes the one the listing its own link or page matched
    # names (and its location, when it had none); never a near-miss's.
    def name_from_page(posting, verdict)
      return unless posting.title_pending? && verdict["verdict"] == "verified_live" && LINK_METHODS.include?(verdict["method"])

      listing = verdict["listing"] || {}
      posting.role_title = listing["title"].to_s.squish.presence || posting.role_title
      posting.location ||= listing["location"].to_s.squish.presence
    end

    # As the matched listing states it; nil when it was not observed (Posting's contract).
    def observed_work_mode(verdict)
      mode = verdict.dig("listing", "work_mode")
      mode unless mode.nil? || mode == "unknown"
    end

    def verdict_reasoning(verdict, result)
      read = if result["outcome"] == "ok" && result["listing_count"]
        "#{result['listing_count']} roles read on #{result['checks'].first['url']}#{', the whole list' if result['complete']}."
      end
      [ verdict["reasoning"], verdict["location_note"], read, by_assistant, "Run #{@run_id}." ].compact_blank.join(" ")
    end

    # Said when the list came from a page the operator's own AI assistant read (4f), and when it was opened.
    def by_assistant
      return if @read_by_assistant.blank?

      days = @read_by_assistant.map { |read| read.listings_read_at.utc.to_date }.uniq.sort
      "From #{@read_by_assistant.one? ? 'a page' : 'pages'} your AI assistant read (opened #{days.to_sentence})."
    end

    def record_check(company, check, purpose:)
      page_check = company.page_checks.create!(
        run_id: @run_id,
        purpose: purpose,
        step: check["step"],
        url: check["url"],
        final_url: check["final_url"],
        outcome: check["outcome"],
        reason: check["reason"],
        read_via: check["method"],
        ats_vendor: check.dig("ats", "vendor"),
        ats_board: check.dig("ats", "board"),
        http_status: check["http_status"],
        listing_count: check["listing_count"],
        stated_total: check["stated_total"],
        explicit_no_openings: check["explicit_no_openings"] || false,
        listings_incomplete: check["listings_incomplete"] || false,
        many_employers: check["many_employers"] || false,
        single_job_posting: check["single_job_posting"] || false,
        next_page_url: check["next_page_url"],
        input_truncated: check["input_truncated"] || false,
        listings: check["listings"] || [],
        listings_read_at: check["listings_read_at"],
        reused_from: reused_read(company, check["reused_from"])&.source_read, # the read that listed them, never a reuse (4f)
        notes: check["notes"],
        content_hash: check["content_hash"],
        checked_at: check["checked_at"],
        duration_ms: check["duration_ms"]
      )
      record_llm(page_check, check["llm"], called_at: check["checked_at"]) if check["llm"]
      page_check
    end

    # The earlier read a check reused its listings from: only ever one of this company's own.
    def reused_read(company, id)
      return if id.nil?

      company.page_checks.find_by(id: id) or raise InvalidResult, "#{company.id}: the reused read #{id} is not this company's"
    end

    def record_llm(page_check, llm, called_at:)
      page_check.llm_calls.create!(
        run_id: @run_id,
        purpose: llm["purpose"],
        model: llm["model"],
        settings: llm["settings"] || {},
        prompt_version: llm["prompt_version"],
        input_tokens: llm["input_tokens"],
        output_tokens: llm["output_tokens"],
        cost_usd: llm["cost_usd"],
        called_at: called_at
      )
    end

    def apply_resolution(company, result)
      url = result["careers_page_url"]
      previous_page = company.careers_page_url

      case result["outcome"]
      when "resolved"
        company.assign_attributes(
          careers_page_url: url,
          ats_type: Resolution.ats_type(company, url, result.dig("ats", "vendor")),
          resolution_status: "resolved", resolution_method: result["method"],
          resolution_confidence: result["confidence"], resolution_candidate_url: nil,
          resolution_failure: nil, resolved_at: Time.current
        )
      when "candidate"
        company.assign_attributes(
          resolution_status: "candidate", resolution_method: result["method"],
          resolution_confidence: result["confidence"], resolution_candidate_url: url, resolution_failure: nil
        )
        # A suggested kind waits for the operator; a kind they set is never overwritten.
        if result["kind_suggestion"] && company.kind.nil?
          company.assign_attributes(kind_suggestion: result["kind_suggestion"], kind_evidence: result["kind_evidence"])
        end
      when "failed"
        company.assign_attributes(
          resolution_status: "failed", resolution_failure: result["failure"],
          resolution_method: nil, resolution_confidence: nil, resolution_candidate_url: nil
        )
      end
      return unless company.changed?

      company.save!
      AuditEvent.record_write!(
        company, actor: ACTOR, model_version: model_version(result),
        reasoning: reasoning(result, previous_page)
      )
    end

    def reasoning(result, previous_page)
      checks = result["checks"]
      text =
        case result["outcome"]
        when "resolved"
          found = Resolution.found_check(result)
          listings = found && found["listing_count"] ? "; #{found['listing_count']} listings read there" : ""
          "Careers page found by #{result['method']} at #{result['confidence']} confidence#{listings}." \
            "#{replacement_note(result, previous_page)}"
        when "candidate"
          "A #{result['confidence']}-confidence careers page, found by #{result['method']}, held for a human to confirm."
        else
          "No careers page found (#{result['failure']}) after #{checks.size} checks."
        end
      [ text, result["evidence"], "Run #{@run_id}." ].compact_blank.join(" ")
    end

    # Why the page on record changed, when it did: it redirected, or it was
    # tried first and did not yield listings.
    def replacement_note(result, previous_page)
      return "" if previous_page.blank? || previous_page == result["careers_page_url"]
      return " The page on record, #{previous_page}, leads here." if result["method"] == "imported"

      " It replaces #{previous_page}, which was not a page listing the company's jobs when checked."
    end

    # The model that served this result's LLM calls, with its request settings.
    def model_version(result)
      llm = (result["checks"].filter_map { |check| check["llm"] } + [ result["match_llm"] ].compact).first or return
      [ llm["model"], (llm["settings"].to_json if llm["settings"].present?) ].compact.join(" ")
    end
  end
end
