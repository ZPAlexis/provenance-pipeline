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

    # `free` (4f): a free check, as the real worker's --free, leaving a page only the AI could read unread.
    def initialize(name, free: false)
      stamp = "#{Time.current.utc.strftime('%Y%m%dT%H%M%SZ')}-#{name}"
      count = (self.class.named[stamp] += 1)
      @run_dir = ROOT.join(count == 1 ? stamp : "#{stamp}-#{count}")
      @free = free
    end

    def free? = @free
    def credential? = !@free

    def run(targets, command:, flags: [])
      results = Array(targets).filter_map { |target| answer(command, target.to_h.deep_symbolize_keys) }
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
      else raise ArgumentError, "the demo's worker doesn't answer #{command}"
      end
    end

    def now = Time.current.utc.iso8601
    def sha(text) = "sha256:#{Digest::SHA256.hexdigest(text.to_s)}"

    # What an AI call cost, at Haiku 4.5's published prices ($1 and $5 a million tokens in and out).
    def llm(purpose, input, output)
      { model: World::LLM, settings: {}, purpose: purpose, prompt_version: "demo", input_tokens: input,
        output_tokens: output, cost_usd: ((input * 1.0) + (output * 5.0)) / 1_000_000 }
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
        base.merge(outcome: "candidate", careers_page_url: company[:careers], method: "llm_link", confidence: "low",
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
      if @free && !board
        page = { url: url, final_url: url, checked_at: now, outcome: "error", reason: Verifier::PagesToRead::NEEDS_READING,
                 method: "render", listings: [], http_status: 200, content_hash: sha("#{company[:key]}#{Date.current}"),
                 notes: "Its roles are listed in the page's own layout: only the AI could list them, which a free check leaves." }
        return base.merge(outcome: "error", reason: Verifier::PagesToRead::NEEDS_READING, complete: false, checks: [ page ], verdicts: [])
      end

      listings = company[:roles].select { |role| World.listed?(role) }.map { |role| listing(company, role) }
      page = { url: url, final_url: url, checked_at: now, outcome: "ok", method: board ? "ats_api:#{board['vendor']}" : "render+llm",
               ats: board, listings: listings, listing_count: listings.size, http_status: 200, listings_read_at: now,
               content_hash: sha(listings.map { |each| each[:url] }.join("\n")),
               llm: (llm("extract", 6_200, 480) unless board) }.compact
      verdicts = Array(target[:postings]).map { |posting| verdict(posting, listings) }
      base.merge(outcome: "ok", complete: true, listing_count: listings.size, checks: [ page ], verdicts: verdicts)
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
