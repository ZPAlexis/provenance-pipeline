module Verifier
  # What a careers page lists, as the operator's own AI assistant read it from a page the app opened for it (4f step 4):
  # checked against that page as it was opened (each role's link one of its links, each title in its text), and kept
  # as evidence, a read like the extractor's: a page check with purpose "reading", read via "assistant". Never a
  # verdict: the free check that follows (`recheck!`) opens the page again and, while its role links are still the ones
  # saved, the app's own matching records the verdicts from the read, as from any earlier read it reuses.
  module AssistantReads
    ACTOR = "agent:assistant".freeze
    SCOPES = %w[page_reads:write].freeze
    # As the worker's contract has them (a spec keeps them in step with workers/verifier/src/verifier/contract.py).
    WORK_MODES = Posting::WORK_MODES
    EMPLOYMENT_TYPES = %w[full_time part_time contract internship temporary unknown].freeze
    EMPLOYER_KINDS = %w[recruiter job_board].freeze
    # A page opened longer ago than this is opened again before its read is saved: what it showed may have changed.
    FRESH_FOR = 1.day
    MAX_LISTINGS = 1_000
    # The free check after a read: what it is asked as, and what Authority lets the assistant start (Authority::RECHECK).
    RECHECK = { "mode" => "free", "after" => "reading" }.freeze

    Read = Data.define(:title, :location, :link, :work_mode, :department, :employment_type)

    module_function

    # Saves the read of `render`, as the assistant: `listings` are hashes as the reading rules ask (title, location, link
    # by number, work_mode, department, employment_type), `page` what the page says of its list. Raises ArgumentError,
    # saving nothing, for a read the page doesn't bear out. Returns the page check.
    def save!(render, listings:, page:, notes:, reported_model:)
      raise ArgumentError, "the page was opened more than a day ago: open it again (part 1) and read it anew" if render.rendered_at < FRESH_FOR.ago
      raise ArgumentError, "give the model you are" if reported_model.to_s.strip.empty?

      reads = Array(listings).map { |listing| read(listing) }
      raise ArgumentError, "at most #{MAX_LISTINGS} roles a page" if reads.size > MAX_LISTINGS

      check_against!(render, reads, page)
      kind = page[:many_employers_kind].presence
      raise ArgumentError, "many_employers_kind is one of #{EMPLOYER_KINDS.join(', ')}, and only when many_employers" if
        (kind && (!page[:many_employers] || !EMPLOYER_KINDS.include?(kind))) || (page[:many_employers] && kind.nil?)

      ApplicationRecord.transaction do
        check = render.company.page_checks.create!(attributes(render, reads, page, notes, reported_model))
        AuditEvent.record_write!(check, actor: ACTOR, digest: %w[listings], reasoning: reasoning(render, check, reported_model))
        check
      end
    end

    # The free check that records the verdicts from a read just saved, asked for as the assistant (its credential's
    # `issued_by`): queued here, under the assistant's credential (page_reads:write), and run by the caller after it,
    # outside it (the caller marks cut-off runs first, outside it too). Nil when a check of the company, or of all tracked
    # companies, is under way: the next check uses the read.
    def recheck!(company)
      return if CheckRun.where(company: company, kind: "company").or(CheckRun.where(kind: "all")).active.exists?

      CheckRun.create!(kind: "company", company: company, requested_by: ACTOR, ceiling_usd: 0, request: RECHECK)
    end

    def read(listing)
      listing = listing.to_h.transform_keys(&:to_s)
      title = listing["title"].to_s.squish
      raise ArgumentError, "every role needs its title, as the page shows it" if title.empty?
      raise ArgumentError, "a title is at most 300 characters: #{title.truncate(60).inspect}" if title.size > 300

      work_mode = listing["work_mode"].presence || "unknown"
      employment = listing["employment_type"].presence || "unknown"
      raise ArgumentError, "work_mode is one of #{WORK_MODES.join(', ')}" unless WORK_MODES.include?(work_mode)
      raise ArgumentError, "employment_type is one of #{EMPLOYMENT_TYPES.join(', ')}" unless EMPLOYMENT_TYPES.include?(employment)

      Read.new(title:, location: listing["location"].to_s.squish.presence, link: listing["link"], work_mode:,
               department: listing["department"].to_s.squish.presence, employment_type: employment)
    end

    # What the page bears out: each link one of its links, each title in its text (or a link's), as shown there.
    def check_against!(render, reads, page)
      unknown = reads.map(&:link).compact.reject { |number| render.link_url(number) }
      raise ArgumentError, "no link of the page has the number#{'s' if unknown.size > 1} #{unknown.uniq.join(', ')} (it has #{render.links.size})" if unknown.any?
      raise ArgumentError, "next_page is a link number the page has" if page[:next_page] && !render.link_url(page[:next_page])

      shown = normal("#{render.text}\n#{render.links.map(&:first).join("\n")}")
      missing = reads.reject { |read| shown.include?(normal(read.title)) }.map(&:title)
      raise ArgumentError, "not on the page as it was opened: #{missing.first(5).map(&:inspect).join(', ')}#{' and more' if missing.size > 5}" if missing.any?

      total = page[:stated_total]
      raise ArgumentError, "stated_total is a count the page states, or none" unless total.nil? || (total.is_a?(Integer) && total >= 0)
    end

    def normal(text) = text.to_s.downcase.gsub(/[[:space:]]+/, " ").strip

    def attributes(render, reads, page, notes, reported_model)
      { run_id: render.run_id, purpose: "reading", step: nil, url: render.url, final_url: render.final_url, outcome: "ok",
        reason: (page[:shows_job_listings] == false ? "not_a_listings_page" : nil), read_via: "assistant",
        http_status: render.http_status, listing_count: reads.size, stated_total: page[:stated_total],
        explicit_no_openings: page[:explicit_no_openings] == true, listings_incomplete: page[:listings_incomplete] == true,
        many_employers: page[:many_employers] == true, single_job_posting: page[:single_job_posting] == true,
        next_page_url: (render.link_url(page[:next_page]) if page[:next_page]),
        input_truncated: render.text_truncated || render.links_truncated,
        listings: reads.map do |read|
          { "title" => read.title, "location" => read.location, "url" => (render.link_url(read.link) if read.link),
            "work_mode" => read.work_mode, "department" => read.department, "employment_type" => read.employment_type }
        end,
        listings_read_at: render.rendered_at, content_hash: render.content_hash, checked_at: render.rendered_at,
        notes: [ notes.to_s.squish.truncate(1_000).presence,
                 "Read by the operator's own AI assistant (#{reported_model.to_s.squish.truncate(100)}, as it reports) from the page the app opened." ]
          .compact.join(" ") }
    end

    def reasoning(render, check, reported_model)
      whole = check.listings_incomplete || check.next_page_url ? "part of its list" : "its list"
      "Read by the operator's AI assistant (#{reported_model.to_s.squish.truncate(100)}, as it reports) from the page the " \
        "app opened at #{render.rendered_at.utc.strftime('%Y-%m-%d %H:%M')} UTC: #{check.listing_count} " \
        "#{'role'.pluralize(check.listing_count)}, #{whole}, checked against the page."
    end
  end
end
