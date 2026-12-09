require "digest"

module Demo
  # Stands in for the Python worker in the demo's seed (5b): answers each command as the worker would have read the
  # made-up pages of Demo::World, on the seed's clock, and fetches nothing at all. What it answers goes through the
  # app's own result contract and write paths, as the worker's results do, so the record it leaves is the app's own:
  # its page checks, verdicts, costs, descriptions and fits. One worker per run, as the real one is.
  class Worker
    attr_reader :run_dir

    # Its runs' names, each once: never written (nothing is), and under a folder of their own, where no real run is, since
    # a run that read the operator's links has its files removed by name.
    ROOT = Rails.root.join("tmp/demo-runs")
    @named = Hash.new(0)

    class << self
      attr_reader :named
    end

    # As the real worker reuses a page's earlier read (config.py's LISTINGS_MAX_AGE_DAYS).
    LISTINGS_MAX_AGE = 14.days

    # `free` (4f): a free check, as the real worker's --free, leaving a page only the AI could read unread. `revoke`: the
    # operator revoking the run's credential on the Agents page while it runs (its next write is refused), with their note.
    def initialize(name, free: false, revoke: nil)
      stamp = "#{Time.current.utc.strftime('%Y%m%dT%H%M%SZ')}-#{name}"
      count = (self.class.named[stamp] += 1)
      @run_dir = ROOT.join(count == 1 ? stamp : "#{stamp}-#{count}")
      @name = name
      @free = free
      @revoke = revoke
    end

    def free? = @free
    def credential? = !@free

    def run(targets, command:, flags: [])
      results = Array(targets).filter_map { |target| answer(command, target.to_h.deep_symbolize_keys) }
      revoked! if @revoke && command == @name
      Verifier::Worker::Run.new(dir: run_dir, results: results.map(&:deep_stringify_keys), stopped: nil)
    end

    private

    def answer(command, target)
      case command
      when "resolve" then resolution(target)
      when "verify", "check" then verification(target)
      when "describe" then description(target)
      when "fit" then fit(target)
      when "portfolio" then portfolio(target)
      when "read" then render(target)
      when "draft" then draft(target)
      when "review" then review(target)
      else raise ArgumentError, "the demo's worker doesn't answer #{command}"
      end
    end

    # The run's credential revoked by the operator, as the Agents page does it, while the run holds it.
    def revoked!
      credential = Authority.credential or raise ArgumentError, "the demo's #{@name} run holds no credential to revoke"
      Current.set(principal: nil) { credential.revoke_by!(AuditEvent::OPERATOR, note: @revoke) }
    end

    def now = Time.current.utc.iso8601
    def sha(text) = "sha256:#{Digest::SHA256.hexdigest(text.to_s)}"

    # What an AI call cost at its model's published prices, a million tokens in and out, as the worker's config.py has them.
    PRICES = { World::LLM => [ 1.0, 5.0 ], World::DRAFT_LLM => [ 4.0, 20.0 ] }.freeze

    def llm(purpose, input, output, model: World::LLM)
      settings = model == World::DRAFT_LLM ? { output_config: { effort: "medium" } } : {}
      price_in, price_out = PRICES.fetch(model)
      { model: model, settings: settings, purpose: purpose, prompt_version: "demo", input_tokens: input,
        output_tokens: output, cost_usd: ((input * price_in) + (output * price_out)) / 1_000_000 }
    end

    def resolution(target)
      company = World.company_at(target[:domain])
      base = { schema_version: 2, kind: "resolution", target_id: target[:id], checks: [] }
      case company&.dig(:found)
      when :resolved
        base.merge(outcome: "resolved", careers_page_url: company[:careers], ats: company[:board],
                   method: company[:board] ? "ats_guess" : "homepage_link", confidence: "high",
                   evidence: "Its home page links to #{company[:careers]}, which lists its open roles.")
      when :candidate
        base.merge(outcome: "candidate", careers_page_url: company[:candidate], method: "llm_link", confidence: "low",
                   evidence: "The only page about joining names its team, not open roles: it may not be where roles are listed.")
      else
        base.merge(outcome: "failed", failure: "not_found", evidence: "No careers page on its site, and no known job board under its name.")
      end
    end

    def listing(company, role)
      { title: role[:title], location: role[:location], url: World.role_url(company, role), work_mode: role[:mode],
        department: "Sales", employment_type: "full_time" }
    end

    def verification(target)
      company = World.company_at(target[:domain]) or return
      url = target[:url]
      base = { schema_version: 2, kind: "verification", target_id: target[:id], url: url }
      return blocked(base, target) if company[:blocked]

      board = company[:board]
      listings = company[:roles].select { |role| World.listed?(role) }.map { |role| listing(company, role) }
      reused = (reused(target, url, listings) unless board)
      if @free && !board && !reused
        page = { url: url, final_url: url, checked_at: now, outcome: "error", reason: Verifier::PagesToRead::NEEDS_READING,
                 method: "render", listings: [], http_status: 200, content_hash: sha("#{company[:key]}#{Date.current}"),
                 notes: "Its roles are listed in the page's own layout: only the AI could list them, which a free check leaves." }
        return base.merge(outcome: "error", reason: Verifier::PagesToRead::NEEDS_READING, complete: false, checks: [ page ], verdicts: [])
      end

      page = reused || { url: url, final_url: url, checked_at: now, outcome: "ok", method: board ? "ats_api:#{board['vendor']}" : "render+llm",
                         ats: board, listings: listings, listing_count: listings.size, http_status: 200, listings_read_at: now,
                         content_hash: sha(listings.map { |each| each[:url] }.join("\n")),
                         llm: (llm("extract", 6_200, 480) unless board) }.compact
      listings = page[:listings].map(&:deep_symbolize_keys)
      verdicts = Array(target[:postings]).map { |posting| verdict(posting, listings) }
      base.merge(outcome: "ok", complete: true, listing_count: listings.size, checks: [ page ], verdicts: verdicts)
    end

    # The page's earlier read, reused as the real worker reuses it: read within 14 days, and the page still linking to
    # the same role pages. Nil when it must be read again.
    def reused(target, url, listings)
      previous = Array(target[:previous]).select { |read| [ read[:url], read[:final_url] ].include?(url) }
                                          .max_by { |read| Time.iso8601(read[:listings_read_at]) } or return
      read_at = Time.iso8601(previous[:listings_read_at])
      urls = ->(list) { Array(list).map { |each| each[:url] || each["url"] }.compact.to_set }
      return if Time.current - read_at > LISTINGS_MAX_AGE || urls.call(previous[:listings]) != urls.call(listings)

      { url: url, final_url: url, checked_at: now, outcome: "ok", method: "reused", reused_from: previous[:page_check_id],
        listings: previous[:listings], listing_count: previous[:listing_count], http_status: 200,
        listings_read_at: previous[:listings_read_at], content_hash: previous[:content_hash],
        notes: "The page links to the same role pages as when it was read on #{read_at.to_date}: its listings were reused, not read again." }
    end

    def verdict(posting, listings)
      index = listings.index { |each| each[:url] == posting[:url] } || listings.index { |each| each[:title] == posting[:title] }
      unless index
        return { posting_id: posting[:id], verdict: "not_found", method: "none",
                 reasoning: "Not among the #{listings.size} roles its careers page lists, the whole list." }
      end

      listed = listings[index]
      { posting_id: posting[:id], verdict: "verified_live", method: listed[:url] == posting[:url] ? "link" : "exact",
        listing_index: index, listing: listed, reasoning: "The page lists \"#{listed[:title]}\" (#{listed[:location]})." }
    end

    def blocked(base, target)
      page = { url: base[:url], checked_at: now, outcome: "inaccessible", reason: "http_403", method: "render", http_status: 403, listings: [] }
      verdicts = Array(target[:postings]).map do |posting|
        { posting_id: posting[:id], verdict: "inaccessible", method: "none", reasoning: "The careers page refused to be read (HTTP 403)." }
      end
      base.merge(outcome: "inaccessible", reason: "http_403", complete: false, checks: [ page ], verdicts: verdicts)
    end

    def description(target)
      posting = Posting.find_by(id: target[:id]) or return
      company = World.company_at(posting.company.domain)
      role = company && World.role(company, posting.role_title)
      base = { schema_version: 2, kind: "description", target_id: target[:id], url: target[:url], checked_at: now }
      return base.merge(outcome: "gone", reason: "the page is gone") unless role

      text = World.description(company, role)
      base.merge(outcome: "ok", text: text, content_hash: sha(text),
                 read_via: company[:board] ? "ats_api:#{company[:board]['vendor']}" : "render")
    end

    def fit(target)
      posting = Posting.find_by(id: target[:id]) or return
      company = World.company_at(posting.company.domain)
      role = company && World.role(company, posting.role_title)
      spec = role&.dig(:fit) or return { schema_version: 2, kind: "fit", target_id: target[:id], outcome: "error", reason: "not in the demo" }

      reading = Reading.new(target[:resume], target[:background])
      result = {
        schema_version: 2, kind: "fit", target_id: target[:id], outcome: "ok", score: spec[:score], level: spec[:level],
        matches: spec[:matches].map { |point, words| { point: point, lines: reading.resume(words) } },
        gaps: spec[:gaps].map { |asks, note| { asks: asks, note: note } }, why: spec[:why], dropped_lines: 0,
        must_haves: reading.musts(role, spec), llm: llm("fit", 4_100, 900)
      }
      return result unless spec[:background] && Array(target[:background]).any?

      result.merge(background_score: spec[:background], background_why: "#{spec[:why]} The background adds to it.",
                   covered: [], preferences: [], background_dropped_lines: 0)
    end

    def portfolio(target)
      link = World::LINKS.find { |each| each[:url] == target[:url] } or return
      { schema_version: 2, kind: "portfolio", target_id: target[:id], url: target[:url], outcome: "ok", skipped: 0, checked_at: now,
        pages: [ { url: link[:url], title: link[:title], text: link[:text], content_hash: sha(link[:text]), read_via: "render" } ] }
    end

    # A careers page opened for the AI assistant to read (4f): its text and links, nothing read by an AI.
    def render(target)
      record = Company.find_by(id: target[:id]) or return
      company = World.company_at(record.domain) or return
      text, links = World.page(company)
      { schema_version: 2, kind: "render", target_id: target[:id], url: target[:url], final_url: target[:url], outcome: "ok",
        http_status: 200, title: "Careers at #{company[:name]}", text: text, links: links, text_truncated: false,
        links_truncated: false, content_hash: sha("#{text}\n#{links.flatten.join("\n")}"), checked_at: now }
    end

    # A cover letter or an outreach note by the in-app drafter (2c), as Demo::Story has it for the application's role.
    def draft(target)
      written = Story.drafted(target[:company], target[:role_title], target[:kind]) or
        return { schema_version: 2, kind: "draft", target_id: target[:id], draft_kind: target[:kind], outcome: "error", reason: "not in the demo" }

      reading = Reading.new(target[:resume], [])
      drew_on = written[:drew_on].flat_map do |words, answers|
        reading.resume(words).map { |line| line.merge(used_for: answers) }
      end
      { schema_version: 2, kind: "draft", target_id: target[:id], draft_kind: target[:kind], outcome: "ok", language: "English",
        subject: written[:subject], body: written[:body], drew_on: drew_on, gaps: written[:gaps].map { |asks, note| { asks: asks, note: note } },
        notes: written[:notes], dropped_lines: 0, llm: llm("draft", 5_200, 650, model: World::DRAFT_LLM) }
    end

    # A resume review by the in-app drafter (2d), its points drawn from the resume, or (flagged) from the background and links.
    def review(target)
      written = Story.reviewed(target[:company], target[:role_title]) or
        return { schema_version: 2, kind: "review", target_id: target[:id], outcome: "error", reason: "not in the demo" }

      reading = Reading.new(target[:resume], target[:not_on_resume])
      cited = lambda do |items, key|
        items.map do |said, from|
          { key => said, lines: from[:resume] ? reading.resume(from[:resume]) : [],
            background_lines: from[:background] ? reading.background(from[:background]) : [] }
        end
      end
      { schema_version: 2, kind: "review", target_id: target[:id], outcome: "ok", language: target[:language] || "English",
        strengths: cited.call(written[:strengths], :point), gaps: written[:gaps].map { |asks, note| { asks: asks, note: note } },
        suggestions: cited.call(written[:suggestions], :change), note: written[:note], dropped_lines: 0,
        llm: llm("review", 5_600, 900, model: World::DRAFT_LLM) }
    end

    # The resume's and the background's lines, cited as the worker cites them: by number, with their text.
    class Reading
      def initialize(resume, background)
        @resume = Resume.lines_of(resume)
        @background = Array(background)
      end

      # The first resume line holding `words`, as [{ line, text }]; none when no line holds them.
      def resume(words)
        index = @resume.index { |line| line.downcase.include?(words.to_s.downcase) }
        index ? [ { line: index + 1, text: @resume[index] } ] : []
      end

      def background(words)
        found = @background.find { |line| line[:text].to_s.downcase.include?(words.to_s.downcase) }
        found ? [ found.slice(:line, :text, :part, :source).compact ] : []
      end

      # Each must-have the role states, and where it is shown: the resume, the background, or nowhere.
      def musts(role, spec)
        Array(role[:musts]).zip(Array(spec[:musts])).map do |asks, shown|
          words = asks.split.find { |word| word.size > 4 } || asks
          lines = shown == "resume" ? (resume(words).presence || resume(spec[:matches].values.first)) : []
          {
            asks: asks, shown_in: shown || "none", lines: lines,
            background_lines: shown == "background" ? background(words) : [],
            note: ({ "none" => "Neither the resume nor the background shows it." }[shown])
          }.compact
        end
      end
    end
  end
end
