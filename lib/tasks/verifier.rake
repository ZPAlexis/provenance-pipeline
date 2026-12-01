namespace :verifier do
  # Each run keeps its targets, results, and report under tmp/ (gitignored):
  # results name real companies from the private target list.
  run_dir = ->(name) { Verifier::Worker.dir_for(name) }

  # A free check (4f): asked for with FREE=1, or run so when no API key is set. No AI anywhere: a page that needs
  # reading is left for the operator's own AI assistant (verifier:to_read lists them), near-misses stay undecided.
  free_check = -> { ENV["FREE"].present? || Verifier::CheckNow.free_only? }
  free_said = "A free check: no AI. A page that needs reading is left for your AI assistant (verifier:to_read lists them)."

  # A name for a new timestamped run directory, or a directory to use as is. `free`: a free check's worker.
  build_worker = lambda do |name_or_dir, free: false|
    dir = name_or_dir.is_a?(Pathname) ? name_or_dir : run_dir.call(name_or_dir)
    worker = Verifier::Worker.new(run_dir: dir, model: ENV["MODEL"].presence, free:)
    unless free || worker.credential?
      puts "Note: no API key in #{Verifier::Worker::CREDENTIAL_FILE}. Pages on a known ATS still work;"
      puts "any page that needs the LLM will stop the run."
    end
    worker
  end

  report_stop = ->(run) { puts "\nSTOPPED EARLY: #{run.stopped}. Results so far are kept in #{run.dir}." if run.stopped }
  # A company proposed to the operator (4b) and chosen by a command has the board it was proposed with read at once,
  # free: here and now, so the command can say what it found.
  board_reads_here = lambda do |&work|
    was = CheckNowJob.queue_adapter
    CheckNowJob.queue_adapter = :inline
    work.call
  ensure
    CheckNowJob.queue_adapter = was
  end
  board_read_said = lambda do |company, since|
    run = company.check_runs.where(kind: "company").where(created_at: since..).newest_first.first
    puts "Its board, read free: #{run.summary || run.error}" if run&.board_read?
  end

  desc "Test A: extract listings from every careers page with a recorded roles count. [MODEL=claude-haiku-4-5]"
  task test_a: :environment do
    test = Verifier::TestA.new
    abort "No companies with a careers page to test." if test.targets.empty?

    puts "Test A: #{test.targets.size} careers pages, model #{ENV['MODEL'].presence || 'default'}\n\n"
    run = build_worker.call("test_a").run(test.targets)
    report = test.evaluate(run.results)

    puts format("\n%-28s %8s %9s %8s %6s  %-22s %s", "company", "recorded", "extracted", "distinct", "stated", "method", "result")
    report.pages.each do |page|
      verdict =
        if page.result.nil? then "not checked"
        elsif page.blocked? then "not measured: #{page.result['reason']}, and no ATS board found"
        elsif !page.yielded? then "FAIL: #{page.result['reason'] || 'no listings'}#{' (page says no openings)' if page.says_no_openings?}"
        elsif page.comparable? && !page.within_tolerance? then "investigate: outside tolerance"
        else "ok#{' (recorded 0: the known parse failure, now read)' if page.known_failure?}"
        end
      if page.ats_fallback?
        why = page.result["reason"].delete_suffix("_ats_fallback").delete_prefix("robots_")
        verdict += " [page not read: robots.txt #{why}; listings from the company's ATS board]"
      end
      puts format("%-28s %8s %9s %8s %6s  %-22s %s", page.company.truncate(28), page.recorded.inspect,
                  page.extracted.inspect, page.distinct_titles.inspect, page.stated_total.inspect,
                  page.result&.dig("method") || "-", verdict)
    end

    puts "\nPages yielding listings: #{report.yielding}/#{report.measured.size} measured (all required)"
    if report.blocked.any?
      puts "Not measured (robots.txt, no ATS board found): #{report.blocked.map(&:company).join(', ')}"
    end
    puts "Counts within tolerance: #{report.agreeing}/#{report.comparable.size} " \
         "(#{(report.agreement * 100).round}%, #{(Verifier::TestA::REQUIRED_AGREEMENT * 100).round}% required)"
    report.known_failures.each do |page|
      puts "Known parse failure #{page.company}: #{page.yielded? ? "now yields #{page.extracted} listings" : 'still yields none'}"
    end
    puts "Cost: #{report.tokens} tokens, est. $#{format('%.4f', report.cost_usd)}"
    puts "\nTEST A: #{report.passed? ? 'PASS' : 'FAIL'}   (details: #{run.dir})"

    run.dir.join("report.json").write(JSON.pretty_generate(
      passed: report.passed?, yielding: report.yielding, measured: report.measured.size, pages: report.pages.size,
      blocked: report.blocked.size, agreeing: report.agreeing, comparable: report.comparable.size,
      cost_usd: report.cost_usd, stopped: run.stopped
    ))
    report_stop.call(run)
  end

  desc "Check one careers page and list what it shows. Usage: rails \"verifier:extract[https://...]\" [MODEL=...]"
  task :extract, [ :url ] => :environment do |_task, args|
    url = args[:url] or abort 'Usage: bin/rails "verifier:extract[https://example.com/careers]"'

    # Domain and name let the worker find the company's ATS board if robots.txt keeps it off the page.
    company = Company.find_by(careers_page_url: url)
    domain = company&.domain || URI.parse(url).host
    run = build_worker.call("extract").run([ { id: "adhoc", url: url, label: url, domain: domain, name: company&.name } ])
    result = run.results.first or abort "No result."

    puts "\n#{result['outcome']}#{" (#{result['reason']})" if result['reason']} via #{result['method'] || '-'}"
    Array(result["listings"]).each { |listing| puts "  - #{listing['title']} [#{listing['work_mode']}] #{listing['location']}" }
    puts "#{result['listing_count'].inspect} listings. #{result['notes']}"
    puts "Cost: est. $#{format('%.4f', result.dig('llm', 'cost_usd').to_f)}" if result["llm"]
    report_stop.call(run)
  end

  # Companies to work on: SLICE keeps those with a posting in that source slice,
  # COMPANY names one company, and LIMIT caps how many, so a run's cost stays a choice.
  select_companies = lambda do |scope|
    scope = scope.where(id: Posting.from_slice(ENV["SLICE"]).select(:company_id)) if ENV["SLICE"].present?
    scope = scope.where("lower(name) = ?", ENV["COMPANY"].strip.downcase) if ENV["COMPANY"].present?
    scope = scope.order(:name)
    ENV["LIMIT"].present? ? scope.limit(Integer(ENV["LIMIT"])) : scope
  end

  money = ->(results) { results.sum { |r| Array(r["checks"]).sum { |check| check.dig("llm", "cost_usd").to_f } } }

  desc "Find careers pages for companies not yet attempted, and record them. Backs up first. [PAGE=on_record|none] " \
       "[IDS=id,id redoes those companies] " \
       "[SLICE=brazil] [LIMIT=n] [MODEL=...]"
  task resolve: :environment do
    # PAGE splits the work: companies with a careers page on record (mostly confirmed at the first step,
    # cheap) from those without one (the whole ladder).
    # IDS redoes named companies whatever their state, e.g. after a fix; each change is audited as usual.
    scope =
      if ENV["IDS"].present?
        Company.where(id: ENV["IDS"].split(",").map(&:strip))
      else
        # Only companies the operator tracks: an archived one, or one proposed to them (4b), is never looked for.
        { nil => Company.tracked.unresolved, "on_record" => Company.tracked.unresolved.with_careers_page,
          "none" => Company.tracked.unresolved.needing_careers_page }.fetch(ENV["PAGE"].presence) do
          abort "PAGE is on_record or none."
        end
      end
    companies = select_companies.call(scope).to_a
    abort "No companies to resolve." if companies.empty?

    # From here on the database holds writes that cannot be regenerated from source.
    puts "Backed up to #{DatabaseBackup.call}"
    targets = Verifier::Resolution.targets(companies)
    outcomes = Hash.new(0)
    invalid = []
    # The run's credential: careers pages and the evidence behind them, nothing else.
    run = Authority.run(Verifier::Ingest::ACTOR, scopes: %w[companies:enrich evidence:write], purpose: "verifier:resolve",
                                               ttl: Authority::BATCH) do
      anonymised = Verifier::Resolution.mark_anonymised!(companies)
      puts "Marked #{anonymised} anonymised compan#{anonymised == 1 ? 'y' : 'ies'} as not resolvable." if anonymised.positive?
      next if targets.empty?

      puts "Resolving #{targets.size} companies, model #{ENV['MODEL'].presence || 'default'}\n\n"
      run = build_worker.call("resolve").run(targets, command: "resolve")
      ingest = Verifier::Ingest.new(run_id: run.id)
      run.results.each do |result|
        outcomes[ingest.resolution(result)] += 1
      rescue Verifier::Ingest::InvalidResult => e
        invalid << e.message
      end
      run
    end
    next puts("Nothing left to resolve.") unless run

    puts "\nRecorded #{run.results.size - invalid.size}/#{targets.size}: #{outcomes.sort.to_h}"
    puts "Candidates waiting for you: #{Verifier::Candidates.pending.count} (bin/rails verifier:candidates)"
    invalid.each { |message| puts "  NOT RECORDED, breaks the result contract: #{message}" }
    puts "Cost: est. $#{format('%.4f', money.call(run.results))}   (details: #{run.dir})"
    report_stop.call(run)
  end

  desc "List low-confidence careers pages waiting for a human to confirm or reject"
  task candidates: :environment do
    pending = Verifier::Candidates.pending
    abort "No candidates waiting." if pending.empty?

    pending.each do |company|
      evidence = company.audit_events.where(actor: Verifier::Ingest::ACTOR).order(:occurred_at).last&.reasoning
      puts "#{company.id}  #{company.name} (#{company.domain || 'no domain'})"
      puts "  #{company.resolution_candidate_url}  [#{company.resolution_method}]"
      puts "  #{evidence}" if evidence
      if company.kind_suggestion
        puts "  Suggested kind: #{company.kind_suggestion}. Confirm it with " \
             "bin/rails \"verifier:kind[#{company.id},#{company.kind_suggestion}]\" (or employer/recruiter/aggregator)."
      end
    end
    puts "\nbin/rails \"verifier:confirm[ID]\" makes it the watched page; bin/rails \"verifier:reject[ID]\" turns it down;"
    puts "URL=\"https://...\" REASON=\"...\" bin/rails \"verifier:set_page[ID]\" sets the right page when you know it."
  end

  desc "Confirm a candidate careers page by hand. Usage: bin/rails \"verifier:confirm[company_id]\""
  task :confirm, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}."
    Verifier::Candidates.confirm!(company)
    puts "#{company.name}: watching #{company.careers_page_url}"
  rescue Verifier::Candidates::NotACandidate => e
    abort e.message.upcase_first
  end

  desc "Reject a candidate careers page by hand. Usage: bin/rails \"verifier:reject[company_id]\""
  task :reject, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}."
    Verifier::Candidates.reject!(company)
    puts "#{company.name}: candidate rejected"
  rescue Verifier::Candidates::NotACandidate => e
    abort e.message.upcase_first
  end

  desc "Show one company: its resolution, watched page, recent page checks, postings, and latest writes. " \
       "Usage: bin/rails \"verifier:status[name or id]\""
  task :status, [ :company ] => :environment do |_task, args|
    company = Verifier::Status.find(args[:company]) or
      abort "No single company matches #{args[:company].inspect}. Try its exact name or its id."
    puts Verifier::Status.lines(company)
  end

  desc "Say what kind of company it is: employer, recruiter, or aggregator. Audited as the operator. " \
       "Usage: [REASON=\"...\"] bin/rails \"verifier:kind[company_id,recruiter]\""
  task :kind, [ :id, :kind ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}."
    Verifier::Candidates.set_kind!(company, args[:kind].to_s.strip, reasoning: ENV["REASON"])
    puts "#{company.name}: #{company.kind}"
    if company.resolution_status == "candidate"
      verb = company.kind == "aggregator" ? "reject" : "confirm"
      puts "Its candidate page is still waiting: bin/rails \"verifier:#{verb}[#{company.id}]\" " \
           "(an aggregator's page of other companies' postings is not its careers page)."
    end
  rescue ArgumentError => e
    abort e.message.upcase_first
  end

  desc "Set a company's careers page by hand, whatever its state. Audited as the operator. " \
       "Usage: URL=\"https://...\" REASON=\"...\" bin/rails \"verifier:set_page[company_id]\""
  task :set_page, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}."
    url = ENV["URL"].presence or abort "Give the page in URL=\"https://...\" (an address can hold commas)."
    reason = ENV["REASON"].presence or abort "Say how you know it is the page in REASON=\"...\": it becomes the audit reasoning."

    # A human correction cannot be regenerated from source, so it is backed up like any batch that writes.
    puts "Backed up to #{DatabaseBackup.call}"
    before = company.careers_page_url || company.resolution_candidate_url
    Verifier::Candidates.set_page!(company, url, reasoning: reason)
    puts "#{company.name}: watching #{company.careers_page_url} (#{company.ats_type})#{" instead of #{before}" if before && before != url}"
  rescue ArgumentError => e
    abort e.message.upcase_first
  end

  # What a check now did, after adding by URL: the answer for a role, and what was read.
  report_check = lambda do |outcome, title|
    answer = { "verified_live" => "STILL LISTED", "not_found" => "NO LONGER LISTED" }.fetch(outcome.answer, nil)
    puts "\n#{title}#{": #{answer}" if answer}#{' (stopped)' unless outcome.finished?}"
    puts "  #{outcome.summary}"
    puts format("  Cost: est. $%.4f   (details: %s)", outcome.cost_usd, outcome.run_dir)
  end

  desc "Add a company by its domain, careers page, or ATS board. Audited as you; backs up first. Reads nothing unless " \
       "CHECK=1, which finds its careers page (when it has none) and reads its roles. PAGE= gives its careers page, " \
       "watched as given. Usage: URL=\"acme.com\" bin/rails verifier:add [COMPANY_NAME=\"Acme\"] [PAGE=\"...\"] [CHECK=1]"
  task add: :environment do
    url = ENV["URL"].presence or abort "Give its domain, careers page, or ATS board in URL=\"...\"."
    # A link refused is refused before anything is backed up or written.
    Verifier::Capture.parse(url)
    Verifier::Capture.careers_page(ENV["PAGE"]) if ENV["PAGE"].present?
    puts "Backed up to #{DatabaseBackup.call}"
    since = Time.current
    # COMPANY_NAME, never NAME: shells set NAME already (WSL sets it to the machine's name).
    added = board_reads_here.call { Verifier::Capture.company!(url, name: ENV["COMPANY_NAME"], page: ENV["PAGE"]) }
    company = added.company
    puts added.note
    board_read_said.call(company, since)
    unless ENV["CHECK"] == "1"
      case company.resolution_status
      when "resolved" then puts "Not read: CHECK=1 reads its roles now."
      when "candidate" then nil # its note says the page waits for you to confirm
      else puts "Not watched until its careers page is found: CHECK=1 finds it and reads its roles, or set it with PAGE=."
      end
      next
    end
    if (why = Verifier::CheckNow.refusal(company))
      abort why
    end

    found = company.resolution_status == "resolved" ? "Reading its careers page" : "Finding its careers page and reading it"
    free = free_check.call
    puts free ? free_said : format("#{found}: at most about $%.2f.", Verifier::CheckNow.ceiling(company))
    outcome = Verifier::CheckNow.company(company, worker: build_worker.call("verify", free:), finder: build_worker.call("resolve"), free:)
    report_check.call(outcome, company.name)
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Add a role by its own page at the employer (or its ATS posting), tracked. Audited as you; backs up first. " \
       "Checked only with CHECK=1, when a TITLE left out is read from its page; without it, TITLE is needed. " \
       "COMPANY_ID adds it at a company on record; WEBSITE names a new one's site when its link doesn't (an ATS link). A " \
       "link on an ATS board has the board watched at once; one showing an ATS posting (gh_jid, ashby_jid) is added as " \
       "that posting once its company's board is on record. Usage: URL=\"https://...\" bin/rails verifier:add_role " \
       "[TITLE=\"...\"] [LOCATION=\"...\"] [SOURCE=\"where you found it\"] [COMPANY=\"name, if new\" | COMPANY_ID=\"...\"] " \
       "[WEBSITE=\"acme.com\"] [CHECK=1]"
  task add_role: :environment do
    url = ENV["URL"].presence or abort "Give the role's own page in URL=\"...\"."
    check = ENV["CHECK"] == "1"
    abort "Give its TITLE=\"...\": added without a check (CHECK=1), nothing reads one from its page." if !check && ENV["TITLE"].blank?
    if ENV["COMPANY_ID"].present?
      company = Company.find_by(id: ENV["COMPANY_ID"]) or abort "No company #{ENV['COMPANY_ID'].inspect}: its id is in its page's address."
    end
    own = Verifier::Capture.parse(url, role: true)
    Verifier::Capture.at_company!(company, own) if company
    puts "Backed up to #{DatabaseBackup.call}"
    since = Time.current
    placed = board_reads_here.call do
      Verifier::Capture.role!(link: url, title: ENV["TITLE"], location: ENV["LOCATION"], source: ENV["SOURCE"],
                              company_name: ENV["COMPANY"], website: ENV["WEBSITE"], company: company, check: check)
    end
    posting = placed.posting
    puts placed.note
    board_read_said.call(posting.company, since)
    unless check
      puts "Not checked: CHECK=1 checks it now, its own page first."
      next
    end

    if (why = Verifier::CheckNow.refusal(posting))
      abort why
    end

    free = free_check.call
    ceiling = Verifier::CheckNow.ceiling(posting)
    puts free ? free_said : format("Checking it: its own page first; at most about $%.2f.", ceiling) if free || ceiling.positive?
    outcome = Verifier::CheckNow.role(posting, worker: build_worker.call("check", free:), finder: build_worker.call("resolve"), free:)
    report_check.call(outcome, "#{posting.company.name} / #{posting.reload.role_title}")
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Set a role's own page at the employer (or its ATS posting): the link each check tries first. Never a job " \
       "board's. Audited as you; backs up first. Usage: URL=\"https://...\" [NOTE=\"why\"] bin/rails \"verifier:own_page[posting_id]\""
  task :own_page, [ :id ] => :environment do |_task, args|
    posting = Posting.find_by(id: args[:id]) or abort "No posting #{args[:id].inspect}. Its id is in verifier:status."
    url = ENV["URL"].presence or abort "Give its own page in URL=\"https://...\"."
    Verifier::Capture.at_company!(posting.company, Verifier::Capture.parse(url, role: true), archived: true)
    puts "Backed up to #{DatabaseBackup.call}"
    Verifier::Capture.own_page!(posting, url, note: ENV["NOTE"])
    puts "#{posting.company.name} / #{posting.role_title}: its own page is #{posting.job_url}"
    if Verifier::Descriptions.moved([ posting ]).any?
      puts "Its description was read from the page before: \"Read it again\" on its page reads it from this one, free (each check does too)."
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Rename a company. Audited as you. Usage: COMPANY_NAME=\"Acme Brasil\" bin/rails \"verifier:rename[company_id]\""
  task :rename, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}."
    name = ENV["COMPANY_NAME"].to_s.strip.presence or abort "Give the name in COMPANY_NAME=\"...\"."
    before = company.name
    ApplicationRecord.transaction do
      company.update!(name: name)
      AuditEvent.record_write!(company, actor: AuditEvent::OPERATOR, reasoning: "Renamed by hand.")
    end
    puts "#{before} is now #{company.name}."
  rescue ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  print_resolution_report = lambda do |report, dir|
    puts format("\n%-28s %-10s %-14s %-7s %s", "company", "outcome", "method", "conf", "result")
    report.cases.each do |c|
      verdict =
        if c.result.nil? then "not checked"
        elsif !c.measured? then "not measured: #{c.result['failure'] || 'known page unreadable'}"
        elsif c.correct? then "correct (#{c.correct_because})"
        elsif c.wrong? then "WRONG at #{c.result['confidence']}: #{c.found_url}"
        else "missed#{": #{c.result['failure']}" if c.result['failure']}#{" (answered #{c.found_url})" if c.found_url}"
        end
      puts format("%-28s %-10s %-14s %-7s %s", c.company.truncate(28), c.outcome || "-", c.result&.dig("method") || "-",
                  c.result&.dig("confidence") || "-", verdict)
    end

    puts "\nBy outcome/method/confidence: #{report.by_method.sort_by { |key, _| key.map(&:to_s) }.map { |key, n| "#{key.compact.join('/')}=#{n}" }.join(', ')}"
    puts "Correct: #{report.correct}/#{report.measured.size} measured (#{(report.share * 100).round}%, " \
         "#{(Verifier::ResolutionTest::REQUIRED_CORRECT * 100).round}% required); not measured: #{report.unmeasured.size}"
    puts "Wrong at high or medium confidence: #{report.wrong.size} (none allowed)"
    puts "Cost: #{report.tokens} tokens, est. $#{format('%.4f', report.cost_usd)}"
    puts "\nRESOLUTION TEST: #{report.passed? ? 'PASS' : 'FAIL'}   (details: #{dir})"

    dir.join("report.json").write(JSON.pretty_generate(
      passed: report.passed?, correct: report.correct, measured: report.measured.size, companies: report.cases.size,
      wrong: report.wrong.size, by_method: report.by_method.transform_keys { |key| key.compact.join("/") },
      cost_usd: report.cost_usd
    ))
  end

  desc "Resolution test: hide known careers pages and find them again from each company's domain. Read-only. " \
       "[SLICE=brazil] [COMPANY=name] [LIMIT=n] [MODEL=...]. Re-score saved runs, no API calls: " \
       "RESULTS=dir[,dir] (a later run wins for a company it covers)"
  task test_resolution: :environment do
    if ENV["RESULTS"].present?
      # Each run's known-page checks sit in its "-known" sibling directory; KNOWN= names them for older runs.
      dirs = ENV["RESULTS"].split(",").map { |dir| Pathname.new(dir.strip) }
      known_dirs = ENV["KNOWN"].present? ? ENV["KNOWN"].split(",").map { |dir| Pathname.new(dir.strip) } : dirs.map { |dir| Pathname.new("#{dir}-known") }
      read = ->(paths) { paths.flat_map { |dir| Verifier::Worker.read_results(dir.join("results.jsonl")) } }
      resolutions = read.call(dirs).index_by { |result| result["target_id"] }.values
      known = read.call(known_dirs).index_by { |result| result["target_id"] }.values
      abort "No results in #{dirs.join(', ')}." if resolutions.empty?

      companies = select_companies.call(Company.with_careers_page.where(id: resolutions.map { |result| result["target_id"] }))
      test = Verifier::ResolutionTest.new(companies.to_a)
      puts "Re-scoring #{resolutions.size} saved resolutions from #{dirs.map(&:basename).join(', ')} (no API calls)"
      dir = run_dir.call("test_resolution_rescore").tap { |path| FileUtils.mkdir_p(path) }
      print_resolution_report.call(test.evaluate(resolutions, known), dir)
      next
    end

    test = Verifier::ResolutionTest.new(select_companies.call(Company.with_careers_page).to_a)
    abort "No companies with a careers page to test." if test.targets.empty?

    puts "Resolution test: #{test.targets.size} companies, known pages hidden, model #{ENV['MODEL'].presence || 'default'}\n\n"
    run = build_worker.call("test_resolution").run(test.targets, command: "resolve")
    known_targets = test.known_page_targets(run.results)
    known = []
    if known_targets.any? && !run.stopped
      puts "\nChecking #{known_targets.size} known pages that resolution answered differently\n\n"
      known = build_worker.call(Pathname.new("#{run.dir}-known")).run(known_targets).results
    end

    print_resolution_report.call(test.evaluate(run.results, known), run.dir)
    report_stop.call(run)
  end

  desc "Test B: verify labeled postings against their company's watched page and compare with the label. Read-only. " \
       "REPLAY=1 matches the listings stored by earlier checks (no page fetched); FRESH=1 reads every watched page " \
       "now (costs API credit). RESULTS=dir[,dir] re-scores saved runs (no API cost; a later run wins for a " \
       "company). NO_LLM=1 leaves near-misses undecided. [COMPANY=name] [IDS=company_id,...] [MODEL=...]"
  task test_b: :environment do
    # Reading every watched page costs API credit, so it is asked for by name, never a default.
    replay, rescore = ENV["REPLAY"].present?, ENV["RESULTS"].present?
    unless replay || rescore || ENV["FRESH"].present?
      abort "Say REPLAY=1 (stored listings, no API cost), RESULTS=dir (re-score a saved run, no API cost), " \
            "or FRESH=1 (reads every watched page now)."
    end

    postings = Posting.includes(:company)
    postings = postings.joins(:company).where("lower(companies.name) = ?", ENV["COMPANY"].strip.downcase) if ENV["COMPANY"].present?
    postings = postings.where(company_id: ENV["IDS"].split(",").map(&:strip)) if ENV["IDS"].present?
    test = Verifier::TestB.new(postings)

    if rescore
      # Saved runs scored again, e.g. after recording hand checks: nothing is read, nothing is spent.
      dirs = ENV["RESULTS"].split(",").map { |dir| Pathname.new(dir.strip) }
      results = dirs.flat_map { |dir| Verifier::Worker.read_results(dir.join("results.jsonl")) }
                    .index_by { |result| result["target_id"] }.values
      abort "No results in #{dirs.join(', ')}." if results.empty?
      mode = "re-scored"
      run = Verifier::Worker::Run.new(dir: run_dir.call("test_b_rescore").tap { |dir| FileUtils.mkdir_p(dir) },
                                      results: results, stopped: nil)
      puts "Test B (re-scored): #{results.size} companies' saved reads from #{dirs.map(&:basename).join(', ')}\n\n"
    else
      targets = replay ? test.replay_targets : test.verify_targets
      if targets.empty?
        abort "No labeled postings at a company with a watched page" \
              "#{' and a verification run that stored whether it read the whole list (runs from 1.4 on)' if replay}."
      end

      flags = ENV["NO_LLM"].present? ? [ "--no-llm" ] : []
      mode = replay ? "replay" : "fresh"
      puts "Test B (#{mode}): #{targets.sum { |t| t[:postings].size }} postings at #{targets.size} companies, " \
           "#{flags.any? ? 'no LLM' : "near-misses judged by #{ENV['MODEL'].presence || 'the default model'}"}\n\n"
      run = build_worker.call("test_b_#{mode}").run(targets, command: replay ? "match" : "verify", flags: flags)
    end
    report = test.evaluate(run.results)

    puts format("\n%-24s %-34s %-14s %-14s %-8s %s", "company", "posting", "label", "verdict", "method", "result")
    report.cases.sort_by { |c| [ c.measured? ? 0 : 1, c.company ] }.each do |c|
      result =
        if c.false_live? then "FALSE LIVE: hand-check whether the role is really there"
        elsif c.agrees_by_hand? then "agrees (your hand check: the label was wrong or stale)"
        elsif c.agrees? then "agrees"
        elsif c.measured? then "disagrees: hand-check whether the label went stale"
        else "not measured: #{c.why_unmeasured}"
        end
      puts format("%-24s %-34s %-14s %-14s %-8s %s", c.company.truncate(24), c.title.truncate(34), c.label,
                  c.verdict || "-", c.result&.dig("method") || "-", result)
    end

    if report.disagreements.any?
      puts "\nDisagreements, with the verifier's reasoning (record what you find with verifier:hand_check):"
      report.disagreements.each do |c|
        puts "  #{c.company} / #{c.title} (#{c.label} -> #{c.verdict}): #{c.result['reasoning']}"
        puts "      posting #{c.posting_id}"
      end
    end
    puts "\nBy method (method, agrees): #{report.by_method.sort_by { |key, _| key.map(&:to_s) }.to_h}"
    puts "Agreement: #{report.agreeing}/#{report.measured.size} measured " \
         "(#{(report.share * 100).round}%, #{(Verifier::TestB::REQUIRED_AGREEMENT * 100).round}% required); " \
         "not measured: #{report.unmeasured.size}"
    puts "Labeled negatives reported live: #{report.false_lives.size} (none allowed unless a hand-check confirms the role)"
    puts "Cost: #{report.tokens} tokens, est. $#{format('%.4f', report.cost_usd)}"
    puts "\nTEST B (#{mode}): #{report.passed? ? 'PASS' : 'FAIL'}   (details: #{run.dir})"

    run.dir.join("report.json").write(JSON.pretty_generate(
      passed: report.passed?, agreeing: report.agreeing, measured: report.measured.size, cases: report.cases.size,
      false_lives: report.false_lives.size, by_method: report.by_method.transform_keys { |key| key.join("/") },
      cost_usd: report.cost_usd, stopped: run.stopped
    ))
    report_stop.call(run)
  end

  desc "Check all tracked companies, as the Roles page does: each one's watched page read, the verdicts on its postings " \
       "recorded, and suggestions brought up to date. Shows the plan and its estimated cost; runs only with GO=1, " \
       "backing up first. RESULTS=dir records a passing Test B run's reads instead of reading those pages again. " \
       "FREE=1 (or no API key set) calls no AI: the pages that need reading are left for your AI assistant. " \
       "[COMPANY=name] [LIMIT=n] [MODEL=...] [NO_LLM=1] [FREE=1]"
  task verify: :environment do
    # Every tracked company (4e), a role on record or not, as the Roles page's check reads them.
    companies = select_companies.call(Verifier::CheckAll.companies).to_a
    abort "No resolved company has postings to verify." if companies.empty?

    # Pages already read (a passing fresh Test B run): recorded as they are, never paid for twice.
    saved = [] # [run_id, result]: each saved read recorded under the run that made it
    to_read = companies
    if ENV["RESULTS"].present?
      wanted = companies.index_by(&:id)
      ENV["RESULTS"].split(",").map { |dir| Pathname.new(dir.strip) }.each do |dir|
        file = dir.join("results.jsonl")
        abort "No results in #{dir}." unless file.exist?
        Verifier::Worker.read_results(file).each do |result|
          next unless result["kind"] == "verification" && wanted.key?(result["target_id"])

          saved.reject! { |_, earlier| earlier["target_id"] == result["target_id"] } # a later run wins
          saved << [ dir.basename.to_s, result ]
        end
        puts "Reusing reads from #{dir.basename} (#{((Time.current - file.mtime) / 3600).round(1)} hours old)."
      end
      puts "#{saved.size} companies' saved reads are recorded as they are, not read again."
      reused = saved.to_set { |_, result| result["target_id"] }
      to_read = companies.reject { |company| reused.include?(company.id) }
    end

    # The plan and its ceiling from the record, as the Roles page's "Check all tracked companies" shows them.
    plan = Verifier::CheckAll.plan(to_read)
    targets = plan.targets
    puts "Plan: verify #{plan.roles} postings at #{plan.companies} companies' watched pages" \
         "#{" (#{plan.without_roles} with no role on record yet, read for new ones)" if plan.without_roles.positive?}."
    puts "  #{plan.via_board} read through a confirmed board (free); #{plan.reusable} have earlier reads to reuse where " \
         "their role links are unchanged (free when they are, a full read every 14 days)."
    free = free_check.call
    if free
      puts "#{free_said} Up to #{plan.to_read} companies' pages may be left unread: those whose roles changed, or were " \
           "last read in full more than 14 days ago."
    else
      puts format("Estimated cost: #{plan.known_cost? ? 'at most' : 'about'} $%.2f, what these pages cost when last read in full" \
                  "#{" (#{plan.unread} never read, priced at an average list: a long list costs more)" if plan.unread.positive?}; less for every page " \
                  "whose roles are unchanged, plus about a cent for near-miss checks.", plan.ceiling)
    end
    next puts("\nNothing run. Run it with GO=1.") unless ENV["GO"].present?

    # From here on, verdicts are written: back up first.
    puts "Backed up to #{DatabaseBackup.call}\n\n"
    flags = ENV["NO_LLM"].present? ? [ "--no-llm" ] : []
    tally = Hash.new(0)
    invalid = []
    run = nil
    record = ->(results, run_id) { Verifier::CheckAll.record(results, run_id, tally, invalid) }

    # The run's credential: verdicts and the evidence behind them, nothing else.
    Authority.run(Verifier::Ingest::ACTOR, scopes: Verifier::CheckAll::SCOPES, purpose: "verifier:verify#{' (free)' if free}",
                                         ttl: Authority::BATCH) do
      saved.group_by(&:first).each { |run_id, pairs| record.call(pairs.map(&:last), run_id) }
      run = build_worker.call("verify", free:).run(targets, command: "verify", flags: flags) if targets.any?
      record.call(run.results, run.id) if run
    end

    recorded = saved.size + (run ? run.results.size : 0) - invalid.size
    puts "\nRecorded #{recorded}/#{saved.size + targets.size} companies: " \
         "#{tally[:written]} verdicts written, #{tally[:unchanged]} confirmed unchanged, " \
         "#{tally[:inconclusive]} inconclusive (no verdict)"
    invalid.each { |message| puts "  NOT RECORDED, breaks the result contract: #{message}" }
    cost = Array(run&.results).sum do |r|
      Array(r["checks"]).sum { |check| check.dig("llm", "cost_usd").to_f } + r.dig("match_llm", "cost_usd").to_f
    end
    puts "Cost of the pages read now: est. $#{format('%.4f', cost)}#{"   (details: #{run.dir})" if run}"
    left = Verifier::PagesToRead.left_by(run&.results)
    puts "#{left} #{'page'.pluralize(left)} left unread: they need reading (verifier:to_read lists them)." if left.positive?
    report_stop.call(run) if run

    # A role whose own page a check moved has its description read again from the new page, free (4e).
    moved = Verifier::Descriptions.reread_moved!(Posting.not_dismissed.where(company: companies).preload(:company))
    puts moved if moved

    # The lists just read, weighed against the search profile: suggestions brought up to date, at no cost.
    if SearchProfile.current
      refresh = Verifier::Suggestions.refresh!(companies)
      puts refresh.summary
      refresh.problems.each { |problem| puts "  #{problem}" }
    end
  end

  desc "How your AI assistant's reads of careers pages compare with the app's AI's latest read of each page before it " \
       "(4f): roles both found, found by one alone, and the list's flags, split by whether the page's text was the same " \
       "at both reads (only those measure the reading alone). Reads the record only; counts, never names. [SINCE=2026-11-30]"
  task compare_reads: :environment do
    since = Date.iso8601(ENV["SINCE"]) if ENV["SINCE"].present?
    pairs = Verifier::ReadComparison.pairs(since:)
    next puts("No page your AI assistant read has an earlier read by the app's AI to compare it with.") if pairs.empty?

    said = lambda do |label, group|
      totals = Verifier::ReadComparison.totals(group)
      next puts("#{label}: none.") if group.empty?

      rate = if totals.pages < Analytics::FLOOR
        "too few pages for a rate (#{totals.pages} of the #{Analytics::FLOOR} it needs)"
      elsif totals.agreement
        "#{(totals.agreement * 100).round}% found by both"
      end
      puts "#{label}: #{totals.pages} #{'page'.pluralize(totals.pages)}. Roles: #{totals.both} found by both, " \
           "#{totals.only_earlier} by the app's AI alone, #{totals.only_assistant} by your AI assistant alone" \
           "#{"; #{rate}" if rate}. Titles differing on the same link: #{totals.titles_differ}. " \
           "Pages whose list flags differ: #{totals.flags_differ}."
    end
    puts "Pages your AI assistant read, each beside the app's AI's latest read of it before: #{pairs.size}."
    said.call("The page's text the same at both (the reading alone)", pairs.select(&:same_text))
    said.call("The page's text changed between them (reading and the page's own changes)", pairs.reject(&:same_text))
    puts "\nPage by page (no names):"
    pairs.each_with_index do |pair, index|
      flags = pair.flags_differ.any? ? "; flags differ: #{pair.flags_differ.join(', ')}" : ""
      puts format("  #%-3d %-12s %3d both, %3d the app's AI alone, %3d your assistant alone, %d days apart%s",
                  index + 1, pair.same_text ? "same text" : "changed", pair.both, pair.only_earlier, pair.only_assistant,
                  pair.days_apart, flags)
    end
  rescue Date::Error
    abort "SINCE is a day, as #{Date.current.iso8601}."
  end

  desc "The careers pages a free check left unread (4f): each tracked company's page that needs reading, oldest " \
       "first, for your AI assistant to read, or a check with the app's AI. Reads the record only."
  task to_read: :environment do
    pages = Verifier::PagesToRead.list
    next puts("No page is waiting to be read: every tracked company's list was read at its latest check.") if pages.empty?

    puts "#{pages.size} #{'page'.pluralize(pages.size)} left unread, oldest first:"
    pages.each do |page|
      puts "  #{page.company.name} (#{page.company.id}): #{page.url}, left #{page.since.utc.strftime('%Y-%m-%d %H:%M')} UTC"
    end
  end

  desc "Look for a free ATS board listing the same roles as each page the LLM had to read, and read through it from " \
       "then on. Never calls the LLM; backs up first. [COMPANY=name] [LIMIT=n]"
  task find_boards: :environment do
    targets = select_companies.call(Company.watched).filter_map { |company| Verifier::Targets.board(company) }
    abort "No company's page was read by the LLM since its board was last looked for." if targets.empty?

    puts "Looking for boards for #{targets.size} companies whose pages the LLM read (no API cost)."
    puts "Backed up to #{DatabaseBackup.call}\n\n"
    names = Company.where(id: targets.pluck(:id)).pluck(:id, :name).to_h
    tally = Hash.new(0)
    # The run's credential: the boards recorded on companies, nothing else.
    run = Authority.run(Verifier::Ingest::ACTOR, scopes: %w[companies:enrich], purpose: "verifier:find_boards",
                                               ttl: Authority::BATCH) do
      run = build_worker.call("find_boards").run(targets, command: "boards")
      ingest = Verifier::Ingest.new(run_id: run.id)
      run.results.each do |result|
        tally[ingest.board(result)] += 1
        puts "  #{names[result['target_id']]}: #{result['outcome']}, #{result['evidence'] || result['reason']}"
      rescue Verifier::Ingest::InvalidResult => e
        puts "  NOT RECORDED, breaks the result contract: #{e.message}"
      end
      run
    end
    puts "\n#{tally['adopted']} boards read in place of their pages from now on; #{tally['rejected']} found but not " \
         "listing the same roles; #{tally['none']} companies with no board found.   (details: #{run.dir})"
    report_stop.call(run)
  end

  desc "Check one role now: its own page at the employer first, then its company's careers page. Records the " \
       "verdict like any check; backs up first. FREE=1 (or no API key set) calls no AI, leaving a page that needs " \
       "reading for your AI assistant. Usage: bin/rails \"verifier:check[posting_id]\" [MODEL=...] [FREE=1]"
  task :check, [ :id ] => :environment do |_task, args|
    posting = Posting.includes(:company).find_by(id: args[:id]) or
      abort "No posting #{args[:id].inspect}. Its id is in verifier:status."
    if (why = Verifier::CheckNow.refusal(posting))
      abort why
    end

    puts "Checking #{posting.company.name} / #{posting.role_title}: " \
         "#{posting.job_url ? "its own page first, #{posting.job_url}" : 'no page of its own on record'}."
    free = free_check.call
    ceiling = Verifier::CheckNow.ceiling(posting)
    if free
      puts free_said
    elsif ceiling.positive?
      puts format("At most about $%.2f, if its careers page has changed and must be read again.", ceiling)
    end
    puts "Backed up to #{DatabaseBackup.call}"
    outcome = Verifier::CheckNow.role(posting, worker: build_worker.call("check", free:), free:)

    answer = { "verified_live" => "STILL LISTED", "not_found" => "NO LONGER LISTED" }.fetch(outcome.answer, "COULDN'T CONFIRM")
    puts "\n#{posting.role_title}: #{outcome.finished? ? answer : 'STOPPED'}"
    puts "  #{outcome.summary}"
    puts format("  Cost: est. $%.4f   (details: %s)", outcome.cost_usd, outcome.run_dir)
  rescue Verifier::Ingest::InvalidResult => e
    abort "NOT RECORDED, breaks the result contract: #{e.message}"
  end

  desc "Track a role: on your watch list, checked by every run and by verifier:check. Audited as you. " \
       "Usage: NOTE=\"why\" bin/rails \"verifier:track[posting_id]\""
  task :track, [ :id ] => :environment do |_task, args|
    posting = Posting.find_by(id: args[:id]) or abort "No posting #{args[:id].inspect}. Its id is in verifier:status."
    puts "Backed up to #{DatabaseBackup.call}"
    Verifier::Tracking.track!(posting, note: ENV["NOTE"])
    puts "#{posting.company.name} / #{posting.role_title}: tracked"
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Dismiss a role for good: never checked or suggested again (track it again to undo). Audited as you. " \
       "Usage: NOTE=\"why\" bin/rails \"verifier:dismiss[posting_id]\""
  task :dismiss, [ :id ] => :environment do |_task, args|
    posting = Posting.find_by(id: args[:id]) or abort "No posting #{args[:id].inspect}. Its id is in verifier:status."
    puts "Backed up to #{DatabaseBackup.call}"
    Verifier::Tracking.dismiss!(posting, note: ENV["NOTE"])
    puts "#{posting.company.name} / #{posting.role_title}: dismissed"
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Archive a company: never checked, suggested from or reviewed again, its tracked and suggested roles archived " \
       "with it (track it again to undo). Refused while it has an open application. A company proposed to you is " \
       "declined, and never proposed again. Audited as you; backs up first. " \
       "Usage: NOTE=\"why\" bin/rails \"verifier:dismiss_company[company_id]\""
  task :dismiss_company, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}: its id is in its page's address."
    abort "Say why: NOTE=\"...\" becomes the audit reasoning." if ENV["NOTE"].blank?
    abort "#{company.name} is already archived." if company.dismissed?

    puts "Backed up to #{DatabaseBackup.call}"
    declined = company.suggested?
    roles = Verifier::Tracking.dismiss_company!(company, note: ENV["NOTE"])
    puts declined ? "#{company.name}: declined, and never proposed again" :
                    "#{company.name}: archived, with #{roles.size} #{roles.one? ? 'role' : 'roles'} in play archived with it"
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Track an archived company again, and the roles archived with it, each as it was (ROLES=0 leaves them " \
       "archived); or a company proposed to you, reading the board it was proposed with now, free (no API key). " \
       "Audited as you; backs up first. Usage: NOTE=\"why\" bin/rails \"verifier:track_company[company_id]\""
  task :track_company, [ :id ] => :environment do |_task, args|
    company = Company.find_by(id: args[:id]) or abort "No company #{args[:id].inspect}: its id is in its page's address."
    abort "Say why: NOTE=\"...\" becomes the audit reasoning." if ENV["NOTE"].blank?
    abort "#{company.name} is already tracked." if company.tracked?

    puts "Backed up to #{DatabaseBackup.call}"
    proposal = company.suggested?
    since = Time.current
    back = board_reads_here.call { Verifier::Tracking.track_company!(company, note: ENV["NOTE"], with_roles: ENV["ROLES"] != "0") }
    puts proposal ? "#{company.name}: tracked" : "#{company.name}: tracked, with #{back.size} #{back.one? ? 'role' : 'roles'} back"
    if proposal
      Verifier::BoardRead.link(company) ? board_read_said.call(company, since) : puts("No known board to read: Check now finds its careers page.")
    end
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "The companies your AI assistant proposed (4b), waiting for you: each with its id, where it was found, " \
       "what its board listed when the app read it, and why it may fit. Track one (verifier:track_company) or decline " \
       "it (verifier:dismiss_company). Reads only."
  task proposals: :environment do
    proposals = Company.suggested.order(:name).to_a
    puts proposals.empty? ? "No proposal waits for you." : "#{proposals.size} #{proposals.one? ? 'proposal waits' : 'proposals wait'} for you:"
    proposals.each do |company|
      proposal = company.proposal || {}
      seen = proposal["seen"] || {}
      board = if seen["board"]
        fitting = ", #{seen['fitting']} holding one of your titles" if seen["fitting"]
        owner = { "confirmed" => "it names the company", "unconfirmed" => "nothing ties it to the company",
                  "another company's" => "another company's" }[seen["owner"]]
        "its board, read free: #{seen['roles']} roles#{fitting}#{" (#{owner})" if owner}"
      else
        "no known board read"
      end
      source = Verifier::Proposals::SOURCES.fetch(proposal["source"], "somewhere")
      puts "\n- #{company.name} (#{company.domain || 'no domain'}), id #{company.id}"
      puts "  found by #{source}#{" (#{proposal['query']})" if proposal['query']}; #{board}"
      puts "  why: #{proposal['why'].to_s.squish.truncate(300)}"
    end
  end

  desc "Fill in each posting's own page at the employer from the listing it already matched. No API cost; " \
       "backs up first."
  task backfill_job_urls: :environment do
    puts "Backed up to #{DatabaseBackup.call}"
    learned = Authority.run(Verifier::Ingest::ACTOR, scopes: %w[postings:verify], purpose: "verifier:backfill_job_urls",
                                                   ttl: Authority::BATCH) { Verifier::JobUrls.backfill! }
    remaining = Posting.not_dismissed.where(job_url: nil).count
    puts "#{learned} postings learned their own page; #{remaining} have none yet " \
         "(never matched live, or the listing they matched had no link)."
  end

  desc "Read roles' descriptions from their own pages: free, never the LLM (2b). One role by its id, or " \
       "ROLES=applications (every role applied to) or ROLES=tracked (every tracked role with a page of its own). " \
       "Usage: bin/rails \"verifier:describe[posting_id]\" or ROLES=applications bin/rails verifier:describe [LIMIT=n]"
  task :describe, [ :id ] => :environment do |_task, args|
    roles =
      if args[:id].present?
        [ Posting.includes(:company).find_by(id: args[:id]) || abort("No role #{args[:id].inspect}: its id is on its page.") ]
      else
        scope = { "applications" => Posting.where(id: Application.select(:posting_id)),
                  "tracked" => Posting.tracked.where.not(job_url: nil) }.fetch(ENV["ROLES"].to_s) do
          abort "Name a role (verifier:describe[posting_id]), or ROLES=applications or ROLES=tracked."
        end
        scope.includes(:company).order(:created_at).limit(ENV["LIMIT"].presence&.to_i).to_a
      end
    abort "No role to read." if roles.empty?

    DatabaseBackup.daily
    puts "Reading #{roles.size == 1 ? 'its description' : "#{roles.size} roles' descriptions"} (free, never the LLM)."
    reads = Verifier::Descriptions.read!(roles, purpose: "verifier:describe", worker: build_worker.call("describe"))
    reads.each { |read| puts "  #{read.posting.company.name} / #{read.posting.role_title}: #{read.summary}" }
    tally = reads.map(&:outcome).tally
    puts "\n#{tally.map { |outcome, count| "#{outcome}: #{count}" }.join(' · ')}; #{reads.count(&:new_version)} new versions."
  end

  desc "What changed since a check of everything, as the audit log's Check results show it: verdicts, suggestions made and " \
       "withdrawn, lists that changed a lot, careers pages, boards, new review questions, refused writes. Read-only. " \
       "[FROM=check_run_id] (by default, since the check before the latest ended)"
  task changes: :environment do
    helpers = ApplicationController.helpers
    points = WhatChanged.points
    point = WhatChanged.point(ENV["FROM"].presence)
    if ENV["FROM"].present? && point.key != ENV["FROM"]
      abort "No check of everything #{ENV['FROM'].inspect}. Points: #{points.map { |p| "#{p.key} (#{p.label})" }.join('; ')}"
    end

    changes = WhatChanged.new(point.at)
    puts "#{point.label}: since #{point.at.utc.strftime('%Y-%m-%d %H:%M UTC')}."
    puts "Other points: #{(points - [ point ]).map { |p| "FROM=#{p.key} (#{p.label})" }.join('; ')}" if points.size > 1
    counts = changes.counts
    puts "\n#{counts.map { |label, count| "#{label}: #{count}" }.join(' · ')}"
    next puts("\nNothing changed since then.") if counts.values.sum.zero?

    line = ->(event, what) { "  #{event.occurred_at.utc.strftime('%m-%d %H:%M')}  #{what}  [#{helpers.actor_label(event.actor)}] #{event.reasoning.to_s.truncate(140)}" }
    role = ->(event) { event.target ? "#{event.target.company.name} / #{event.target.role_title}" : Array(event.changes_made["role_title"]).compact.first }
    changes.verdicts.each do |state, events|
      puts "\n#{Posting::ANSWER_LABELS.fetch(state, state.to_s.humanize)} (#{events.size})"
      events.each { |event| puts line.call(event, "#{role.call(event)}: #{helpers.change_summary(event)}") }
    end
    { "New suggestions" => changes.suggested, "Suggestions withdrawn" => changes.withdrawn }.each do |heading, events|
      puts "\n#{heading} (#{events.size})" if events.any?
      events.each { |event| puts line.call(event, role.call(event)) }
    end
    if changes.lists.any?
      puts "\nPages changed a lot (#{changes.lists.size}): each is a question on the Review page"
      changes.lists.each { |change| puts "  #{change.company.name}: #{change.summary}" }
    end
    { "Careers pages" => changes.careers_pages, "Boards" => changes.boards }.each do |heading, events|
      puts "\n#{heading} (#{events.size})" if events.any?
      events.each { |event| puts line.call(event, "#{event.target&.name}: #{helpers.company_change(event)}") }
    end
    if changes.descriptions.any?
      puts "\nDescriptions changed (#{changes.descriptions.size})"
      changes.descriptions.each do |version|
        puts "  #{version.first_read_at.utc.strftime('%m-%d %H:%M')}  #{version.posting.company.name} / #{version.posting.role_title}: " \
             "now #{version.words} words"
      end
    end
    if changes.questions.any?
      puts "\nNew review questions (#{changes.questions.size})"
      changes.questions.each { |item| puts "  #{item.id}  [#{item.status}] #{helpers.review_question(item)}" }
    end
    if changes.refused.any?
      puts "\nRefused writes (#{changes.refused.size})"
      changes.refused.each { |event| puts line.call(event, "refused") }
    end
  end

  desc "Bring suggestions up to date: each watched company's latest list weighed against the saved search profile, " \
       "written as agent:suggester. No API cost; backs up first (at most once a day). PREVIEW=1 shows what it " \
       "would suggest and writes nothing. [COMPANY=name] [LIMIT=n]"
  task suggest: :environment do
    profile = SearchProfile.current or abort "No search profile is saved yet: save one on the Profile page."
    puts "Profile: #{profile.titles.join(', ')}#{" in #{profile.places.join(', ')}" if profile.places.any?}"

    if ENV["PREVIEW"].present?
      preview = Verifier::Suggestions.preview(profile)
      preview.new_roles.each { |fit| puts "  + #{fit.company.name} / #{fit.listing['title']} (#{fit.listing['location']})" }
      puts "Would suggest #{preview.new_roles.size} new roles from #{preview.weighed} weighed at #{preview.companies} " \
           "companies; #{preview.on_record.size} more fit but are on record, #{preview.ruled_out.size} ruled out. Nothing written."
      preview.problems.each { |problem| puts "  Not weighed: #{problem}" }
      next
    end

    refresh = Verifier::Suggestions.refresh!(select_companies.call(Company.watched), profile: profile,
                                             worker: Verifier::Worker.new(run_dir: run_dir.call("suggest")))
    puts refresh.summary
    puts "   (details: tmp/verifier/#{refresh.run_id})" if refresh.run_id
  end

  desc "Record a check you made yourself at the employer's page as a posting's verdict, audited as you. " \
       "Usage: VERDICT=not_found NOTE=\"what you saw\" [ROLES=n] [WORK_MODE=remote] " \
       "bin/rails \"verifier:hand_check[posting_id]\""
  task :hand_check, [ :id ] => :environment do |_task, args|
    posting = Posting.find_by(id: args[:id]) or abort "No posting #{args[:id].inspect}. Its id is in verifier:status."
    roles = ENV["ROLES"].presence && Integer(ENV["ROLES"], exception: false)
    abort "ROLES must be a whole number." if ENV["ROLES"].present? && roles.nil?

    # A human check cannot be regenerated from source, so it is backed up like any batch that writes.
    puts "Backed up to #{DatabaseBackup.call}"
    Verifier::HandCheck.record!(posting, verdict: ENV["VERDICT"].to_s.strip, note: ENV["NOTE"], roles: roles,
                                         work_mode: ENV["WORK_MODE"].presence)
    puts "#{posting.company.name} / #{posting.role_title}: #{posting.verification_state}, checked by hand"
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Undo the verifier's latest verdict on a posting, restoring what it replaced. Audited as you. " \
       "Usage: REASON=\"why the verdict was wrong\" bin/rails \"verifier:undo_verdict[posting_id]\""
  task :undo_verdict, [ :id ] => :environment do |_task, args|
    posting = Posting.find_by(id: args[:id]) or abort "No posting #{args[:id].inspect}. Its id is in verifier:status."

    # A correction cannot be regenerated from source, so it is backed up like any batch that writes.
    puts "Backed up to #{DatabaseBackup.call}"
    Verifier::HandCheck.undo_verdict!(posting, reasoning: ENV["REASON"])
    puts "#{posting.company.name} / #{posting.role_title}: back to #{posting.verification_state}"
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    abort e.message.upcase_first
  end

  desc "Remove the run folders whose files quote the resume (drafts, resume reviews, fit), left from before a run's " \
       "files were removed as soon as read. The record keeps what was written. PREVIEW=1 lists them only."
  task forget_private_runs: :environment do
    runs = Verifier::Worker.private_runs
    abort "No run folder quotes the resume." if runs.empty?

    runs.each { |dir| puts "#{ENV['PREVIEW'].present? ? 'Would remove' : 'Removing'} #{dir.relative_path_from(Rails.root)}" }
    runs.each { |dir| FileUtils.rm_rf(dir) } unless ENV["PREVIEW"].present?
    puts ENV["PREVIEW"].present? ? "#{runs.size} would go; run again without PREVIEW to remove them." : "Removed #{runs.size}."
  end
end
