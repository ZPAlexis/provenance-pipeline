module Verifier
  # Adding to the watch list by hand (1.5d): a company from its domain, its
  # careers page, or its ATS board; a role from its own page at the employer,
  # its title as the operator reads it, and where they found it. Only the
  # operator adds, and each addition is audited as theirs. Nothing is fetched
  # here: the first read is a check now, which finds the company's careers page
  # first when there is none, trying the page the link gave.
  module Capture
    ACTOR = AuditEvent::OPERATOR

    # Job boards list other companies' roles, and are never fetched: never a careers page,
    # nor a role's own page. A job board's link sits beside a role, as where it was found.
    JOB_BOARDS = /(?:\A|\.)(?:linkedin\.com|indeed\.com|glassdoor\.com|ziprecruiter\.com|wellfound\.com|angel\.co|
                  monster\.com|simplyhired\.com|jooble\.org|talent\.com|builtin\.com|remoteok\.com|
                  weworkremotely\.com|remotive\.com)\z/x

    # Mirrors workers/verifier/src/verifier/ats.py detect: a known ATS board in a link, whatever page of it.
    BOARDS = {
      "greenhouse" => %r{\Ahttps?://(?:boards|job-boards)(?:\.eu)?\.greenhouse\.io/(?!embed/)([\w-]+)},
      "lever" => %r{\Ahttps?://jobs(?:\.eu)?\.lever\.co/([\w.-]+)},
      "ashby" => %r{\Ahttps?://jobs\.ashbyhq\.com/([\w.%-]+)}
    }.freeze
    GREENHOUSE_EMBED = %r{\Ahttps?://(?:boards|job-boards)(?:\.eu)?\.greenhouse\.io/embed/job_board}
    WORKDAY = %r{\Ahttps?://([\w-]+)\.(wd\d+)\.myworkdayjobs\.com/(?:[a-z]{2}-[A-Z]{2}/)?(?!wday/)([\w-]+)}
    # An Oracle Cloud careers site, with the place its page is filtered to (?locationId=), as ats.py reads it.
    ORACLE = %r{\Ahttps?://([\w-]+)\.fa\.([\w-]+)\.oraclecloud\.com/hcmUI/CandidateExperience/[\w-]+/sites/([\w-]+)}

    # Careers sites hosted for many companies: the host names the vendor, never the company.
    HOSTED = /(?:\A|\.)(?:gupy\.io|recruitee\.com|teamtailor\.com|bamboohr\.com|breezy\.hr|workable\.com|
              smartrecruiters\.com|personio\.(?:de|com)|jobvite\.com|icims\.com|taleo\.net|successfactors\.(?:com|eu)|
              pinpointhq\.com|applytojob\.com|comeet\.com|freshteam\.com|zohorecruit\.com|rippling\.com|
              myworkdayjobs\.com|oraclecloud\.com|greenhouse\.io|lever\.co|ashbyhq\.com)\z/x
    # Leading labels that name a careers site, not the company: careers.acme.com is acme.com.
    SITE_LABELS = %w[www careers career jobs job work apply join talent boards job-boards].freeze

    # A LinkedIn job's id, in whatever link to it: /jobs/view/<slug>-<id>, /jobs/view/<id>, ?currentJobId=<id>.
    LINKEDIN_JOB = %r{(?:/jobs/view/(?:[^/?#]*-)?|[?&]currentJobId=)(\d{6,})}
    # Mirrors workers/verifier/src/verifier/links.py TRACKING: query parameters that track a visit, not a role.
    TRACKING = %w[utm_ gh_src trk].freeze
    SAME_HOSTS = { "boards.greenhouse.io" => "job-boards.greenhouse.io", "boards.eu.greenhouse.io" => "job-boards.eu.greenhouse.io" }.freeze

    # What a pasted link or domain says: where the company's roles may be listed, and who it is.
    Link = Data.define(:url, :page, :domain, :board, :name)
    # A company added or found, and whether finding it tracked it again (it was archived).
    Added = Data.define(:company, :created, :note, :tracked_again) do
      def initialize(company:, created:, note:, tracked_again: false) = super
    end
    Placed = Data.define(:posting, :created, :note)

    module_function

    # The company the operator pasted, found or added. A page given in the link (a careers page, an ATS board) is
    # kept as the one to try first while the company has no watched page. A careers page given apart (4a) is
    # watched as given, set by hand, so the company is watched with no read; one already watched is never changed
    # here. Nothing is written when anything is refused.
    # Since 4g the operator's own AI assistant adds one so too, on their word (`actor`, with their reason in `note`): a
    # company they archived is tracked again only when they say so (`track_again`), never on its own.
    def company!(input, name: nil, page: nil, actor: ACTOR, note: nil, track_again: false)
      link = parse(input)
      given = careers_page(page) if page.to_s.strip.present? # refused, if it is, before anything is written
      ApplicationRecord.transaction do
        added = company_from(link, name, actor, note:, track_again:)
        given ? watched_at!(added, given, actor) : added
      end
    end

    # The role the operator pasted, tracked: pasting it is choosing it. Found on record by
    # where it was found (its LinkedIn job), its own link, or its title at the company when
    # that has no link yet; a suggested or dismissed role is tracked, its missing links filled in.
    # A new role needs its title, unless a check is to name it (`check:`), reading one from its own page; till then it
    # waits, named "(title pending)". Since 4e the pages add every role so: checked right after when that is free, its
    # page offering Check now, with what it could cost, when not. From a company's page (`company:`, 4a), the role is
    # added there: refused at an archived company, or for a link on another company's site or board on record.
    # Nothing is written when anything is refused.
    # `note`, the reason given (the client's, on the operator's word), goes on the record after what was added.
    # Since 4e ("add by link"): the company's own `website`, given when the link doesn't name it (an ATS posting), finds
    # it on record or names a new one; a link on its ATS board has the board watched at once, the ATS confirming it,
    # when the operator adds it to a company not watched yet; and a careers-page link showing an ATS posting (gh_jid,
    # ashby_jid) is added as that posting when the company's board there is on record.
    def role!(link:, title: nil, location: nil, source: nil, company_name: nil, company: nil, website: nil, check: false, note: nil,
              actor: ACTOR, track_again: false)
      title = title.to_s.squish
      pasted = own = parse(link, role: true)
      domain = website_domain(website)
      own = with_website(own, domain) if domain && !company
      embed = embedded(own.url)
      own = own.with(page: careers_page_of(own.url)) if embed && own.page.nil?
      source = source_link(source)
      at_company!(company, own) if company
      ApplicationRecord.transaction do
        known = by_source(source)
        elsewhere!(known, company) if known && company
        # Whose board the link is on, as the record stands before anything here is written: finding the website's
        # company may give it that board as its page to try first, and read after, the board would look like its own.
        owner = board_owner(own)
        added = company_from(own, company_name, actor, note:, track_again:) unless known || company
        company ||= known&.company || added.company
        board_elsewhere!(company, owner) if domain && added
        notes = [ (gave_website!(company, domain, actor) if domain && added) ]
        notes << watch_board!(company, own, owner, actor) if actor == ACTOR
        if embed
          posting = embedded_posting(company, embed)
          notes << embedded_note(embed, posting)
          own = parse(posting, role: true) if posting
        end
        # A role found by where it was found, at a company archived, or a role added at a company proposed (4b).
        again = chosen_again(company, own.url, actor, track_again:) if known || company.suggested?
        known ||= by_link(company, own.url) || (by_link(company, pasted.url) if posting) || (by_title(company, title) if title.present?)
        note = [ ("Pasted as #{pasted.url}." if posting), note.to_s.squish.presence ].compact.join(" ").presence
        placed = known ? choose!(known, own, source, note, actor) : create_role!(company, own, title.presence, location, source, check, note, actor)
        before = again || (added.note if added&.created || added&.tracked_again)
        placed.with(note: [ before, placed.note, *notes.compact ].compact.join(" "))
      end
    end

    # --- Adding by link (4e) -------------------------------------------------

    # Query parameters a careers page on the company's own site uses to show one posting of the ATS embedded in it,
    # by the posting's id on that ATS, and what the id looks like there.
    EMBEDDED = { "gh_jid" => [ "greenhouse", /\A\d{4,}\z/ ], "ashby_jid" => [ "ashby", /\A[0-9a-f-]{8,}\z/i ] }.freeze
    VENDOR_NAMES = { "greenhouse" => "Greenhouse", "ashby" => "Ashby" }.freeze

    # [vendor, id] of the ATS posting a careers-page link shows (?gh_jid=, ?ashby_jid=); nil for any other link, a link
    # on the ATS itself included.
    def embedded(url)
      return if board(url)

      query = Rack::Utils.parse_query(URI.parse(url).query)
      EMBEDDED.each do |param, (vendor, form)|
        id = query[param].to_s.strip
        return [ vendor, id ] if id.match?(form)
      end
      nil
    end

    # The careers page a link showing an embedded posting is on: the link without the posting's id or a visit's tracking.
    def careers_page_of(url)
      uri = URI.parse(url)
      query = URI.decode_www_form(uri.query.to_s).reject { |name, _| EMBEDDED.key?(name) || name.downcase.start_with?(*TRACKING) }
      uri.query = query.empty? ? nil : URI.encode_www_form(query)
      uri.fragment = nil
      uri.to_s
    end

    # The embedded posting's own page on its ATS, built from the company's board there on record (a board found for its
    # site, or its careers page on that board); nil when it has none of that vendor.
    def embedded_posting(company, (vendor, id))
      token = (company.board_token if company.board_vendor == vendor)
      watched = board(company.careers_page_url.to_s) if company.careers_page_url
      token ||= watched[1] if watched && watched[0] == vendor
      return if token.blank?

      vendor == "greenhouse" ? "#{Resolution.board_url(vendor, token)}/jobs/#{id}" : "#{Resolution.board_url(vendor, token)}/#{id}"
    end

    def embedded_note((vendor, _id), posting)
      name = VENDOR_NAMES.fetch(vendor)
      shows = "Its link shows #{name.start_with?(/[AEIOU]/) ? 'an' : 'a'} #{name} posting"
      return "#{shows}: added as that posting, #{posting}." if posting

      "#{shows} from a board not on record yet: its first check finds the posting on the careers page, and its own page " \
        "moves there; its description is read from there."
    end

    # The domain of the company's own website, given beside the link (4e); a job board, an ATS or a hosted careers site
    # is refused: none of them names the company.
    def website_domain(input)
      return if input.to_s.strip.empty?

      site = parse(input)
      site.domain or raise ArgumentError, "give the company's own website: #{host(site.url).delete_prefix('www.')} hosts careers pages, not its site"
    end

    # A link that names no domain (an ATS posting, a hosted careers site) takes the website's, and its name; a link on
    # the company's own site keeps its own, the website set aside.
    def with_website(link, domain)
      return link if link.domain

      link.with(domain: domain, name: guessed_name(link.url, nil, domain))
    end

    # A link on a board on record as another company's (`other`, read before anything was written), given with a
    # website: the role isn't at the website's company.
    def board_elsewhere!(company, other)
      return if other.nil? || other == company

      raise ArgumentError, "that link is on #{other.name}'s board, on record; the website given is #{company.name}'s"
    end

    # The company on record whose ATS board a link is on: found for its site, or watched at it. Nil for none.
    def board_owner(link)
      return unless link.board

      first_at(board_vendor: link.board[0], board_token: link.board[1]) || (first_at(careers_page_url: link.page) if link.page)
    end

    # The company on record at a board or a page: the first added, should two be (nothing in the database keeps a board
    # or a page to one company), never whichever row the database happens to return first.
    def first_at(**where) = Company.where(**where).order(:created_at, :id).first

    # The website kept as the company's domain when it has none (a company on record by its board alone); one with
    # another domain keeps it, and says so. Nil when there is nothing to say.
    def gave_website!(company, domain, actor)
      return if company.domain == domain
      return "#{company.name} keeps its domain, #{company.domain}." if company.domain.present?

      company.update!(domain: domain)
      AuditEvent.record_write!(company, actor: actor, reasoning: "Its website, given with a role's link: #{domain}.")
      "Its website: #{domain}."
    end

    # A role's link on its company's ATS board, added by the operator (4e): the board is the company's careers page,
    # watched at once (the ATS confirms whose board it is), unless the company is watched already, a page found for
    # it waits for the operator, or the board is another company's on record (`owner`, read before anything was
    # written). Read through the board's API, free. Says so; nil when nothing was set.
    def watch_board!(company, own, owner, actor)
      return unless own.board && own.page && company.resolution_status.in?([ nil, "failed" ])
      return if company.kind == "aggregator" || (owner && owner != company)

      Candidates.set_page!(company, own.page, reasoning: "Its ATS board, from a role's link (#{own.url}): watched at once.", actor: actor)
      "Its board, #{own.page}, is watched: read free."
    end

    # A role's own page at the employer, as the operator gives it (4a): the link each check tries first to find it.
    # An employer's page or its ATS posting, never a job board's, never on another company's site or board on
    # record, and never another role's there. Audited as theirs, with their note if they give one.
    def own_page!(posting, link, note: nil, actor: ACTOR)
      own = parse(link, role: true)
      # A careers-page link showing the posting from its ATS (4e): the posting itself, once the company's board is on record.
      shown = (embedded = embedded(own.url)) && embedded_posting(posting.company, embedded)
      own = parse(shown, role: true) if shown
      at_company!(posting.company, own, archived: true)
      raise ArgumentError, "that is already its own page" if posting.job_url && link_key(posting.job_url) == link_key(own.url)
      if (other = by_link(posting.company, own.url))
        raise ArgumentError, "that link is #{other.role_title}'s own page, on record at #{posting.company.name}"
      end

      ApplicationRecord.transaction do
        posting.update!(job_url: own.url)
        AuditEvent.record_write!(posting, actor: actor, reasoning: [ "Its own page set #{Tracking.by(actor)}.", note.to_s.squish.presence ].compact.join(" "))
      end
      posting
    end

    def parse(input, role: false)
      text = input.to_s.strip
      raise ArgumentError, role ? "paste the link to the role's own page" : "paste a company's domain, careers page, or ATS board" if text.empty?

      url = web(text)
      if host(url).match?(JOB_BOARDS)
        instead = role ? "the role's own page at the employer, or on its ATS; the job board's link can go in where you found it" :
                         "the employer's domain or careers page"
        raise ArgumentError, "that link is on #{host(url).delete_prefix('www.')}, a job board: its links are never read. Paste #{instead} instead."
      end

      board = board(url)
      hosted = host(url).match?(HOSTED)
      domain = (company_domain(host(url)) unless hosted)
      Link.new(url: url, page: page(url, board, hosted, role), domain: domain, board: board, name: guessed_name(url, board, domain))
    end

    # Where the company's roles are listed, as the link shows it: its board's own page (whichever
    # page of the board was pasted), a hosted careers site, or the page itself. A bare domain names
    # none, nor does a role's page on the company's own site: its careers page is found from the domain.
    def page(url, board, hosted, role)
      return Resolution.board_url(*board) if board
      return hosted_site(url) if hosted && role
      return url if hosted

      url if !role && URI.parse(url).path.to_s.delete_suffix("/").present?
    end

    # [vendor, board] when the link is on a known ATS board.
    def board(url)
      if url.match?(GREENHOUSE_EMBED)
        token = Rack::Utils.parse_query(URI.parse(url).query)["for"]
        return [ "greenhouse", token ] if token.present?
      end
      if (match = url.match(WORKDAY))
        tenant, instance, site = match.captures
        return [ "workday", "#{tenant}.#{instance}/#{site}" ]
      end
      if (match = url.match(ORACLE))
        pod, region, site = match.captures
        location = Rack::Utils.parse_query(URI.parse(url).query)["locationId"]
        return [ "oracle", [ "#{pod}.fa.#{region}", site, location.presence ].compact.join("/") ]
      end
      BOARDS.each { |vendor, pattern| (match = url.match(pattern)) and return [ vendor, match[1] ] }
      nil
    end

    def company_from(link, name, actor, note: nil, track_again: false)
      company = existing(link, name)
      return create!(link, name, actor, note:) unless company

      again = chosen_again(company, link.url, actor, track_again:)
      note = if company.resolution_status == "resolved"
        "#{company.name} is #{'already ' unless again}watched."
      elsif company.resolution_status == "candidate"
        "#{company.name} has a careers page waiting for you to confirm."
      else
        try_first!(company, link, actor)
        "#{company.name} was on record without a careers page."
      end
      Added.new(company: company, created: false, note: [ again, note ].compact.join(" "), tracked_again: again.present?)
    end

    # A company the operator archived, chosen again by pasting a link to it, or to a role there (4a): tracked again,
    # its roles archived with it left as they are. A company proposed to them (4b), chosen the same way, is tracked, its
    # board read at once, free. Returns what was done, in a sentence, or nil.
    # The operator's own AI assistant (4g) tracks an archived company again only when they say so (`track_again`): one
    # archived was declined or let go, and pasting its link to the client is not choosing it again.
    def chosen_again(company, url, actor, track_again: false)
      return if company.tracked?
      if company.dismissed? && actor != ACTOR && !track_again
        raise ArgumentError, "#{company.name} is archived: you declined it or let it go. Ask the operator; if they want it " \
                             "back, add it again saying so (track_again)"
      end

      proposal = company.suggested?
      Tracking.track_company!(company, note: "Added by URL: #{url}.", with_roles: false, actor: actor)
      return "#{company.name} was archived: tracked again (its archived roles stay archived)." unless proposal

      "#{company.name} was proposed to you: tracked#{BoardRead.link(company) ? ', and the board it was proposed with is read now, free' : ''}."
    end

    # A link on the company's own site finds it by its domain alone. One on an ATS or a hosted site finds it by its board
    # or page, then by name; with a website given (4e), by the website's domain first, and by name only a company with no
    # domain or that one.
    def existing(link, name)
      by_domain = Company.find_by(domain: link.domain) if link.domain
      return by_domain if by_domain || (link.domain && !host(link.url).match?(HOSTED))

      by_board = link.board && first_at(board_vendor: link.board[0], board_token: link.board[1])
      by_page = link.page && (first_at(careers_page_url: link.page) || first_at(resolution_candidate_url: link.page))
      named = Company.where("lower(name) = ?", (name.presence || link.name).downcase)
      by_board || by_page || (link.domain ? named.where(domain: [ nil, link.domain ]) : named).first
    end

    def create!(link, name, actor, note: nil)
      company = Company.new(name: name.presence&.strip || link.name, domain: link.domain, careers_page_url: link.page)
      ApplicationRecord.transaction do
        company.save!
        AuditEvent.record_write!(company, actor: actor,
                                          reasoning: [ "Added by URL#{" #{Tracking.by(actor)}" unless actor == ACTOR}: #{link.url}.",
                                                       note.to_s.squish.presence ].compact.join(" "))
      end
      Added.new(company: company, created: true, note: "#{company.name} added.")
    end

    # A careers page given apart, as it will be watched: an ATS board's own page whichever page of it was pasted,
    # a hosted site's page, or the page itself; never a job board.
    def careers_page(input)
      link = parse(input)
      link.page || link.url
    end

    # The company watched at the careers page given when it was added, set by hand as on its page (4a); one already
    # watched keeps its page, and the note says where.
    def watched_at!(added, url, actor)
      company = added.company
      note = if company.resolution_status == "resolved"
        "#{company.name} keeps its watched page, #{company.careers_page_url}: change it on its page if that is wrong." unless company.careers_page_url == url
      else
        Candidates.set_page!(company, url, reasoning: "Given when added.", actor: actor)
        "Watched at #{url}, as given."
      end
      note ? added.with(note: "#{added.note} #{note}") : added
    end

    # The company on record a link belongs to by its domain or its board, the strong signs (a name alone never is).
    def owner(link)
      return Company.find_by(domain: link.domain) if link.domain

      first_at(board_vendor: link.board[0], board_token: link.board[1]) if link.board
    end

    # A role added or changed at a company the operator chose: tracked (unless `archived:` is fine, as for a role's
    # own page), and the link not another company's on record.
    def at_company!(company, own, archived: false)
      raise ArgumentError, "#{company.name} is archived: track it again before adding a role there" if company.dismissed? && !archived

      other = owner(own)
      return if other.nil? || other == company

      raise ArgumentError, "that link is #{other.name}'s (#{host(own.url).delete_prefix('www.')}), on record: it isn't a role at #{company.name}"
    end

    def elsewhere!(known, company)
      return if known.company == company

      raise ArgumentError, "that role is on record at #{known.company.name}: add it there, or check where you found it"
    end

    def try_first!(company, link, actor)
      return if link.page.blank? || company.careers_page_url == link.page

      ApplicationRecord.transaction do
        company.update!(careers_page_url: link.page)
        AuditEvent.record_write!(company, actor: actor, reasoning: "Added by URL: #{link.url}, the careers page to try first.")
      end
    end

    # --- A role ------------------------------------------------------------------

    # Where the operator found the role: kept, never fetched. A LinkedIn job is kept by its id alone.
    def source_link(input)
      return if input.to_s.strip.empty?

      url = web(input.to_s.strip)
      (id = linkedin_id(url)) ? "https://www.linkedin.com/jobs/view/#{id}" : url
    end

    def linkedin_id(url) = (url[LINKEDIN_JOB, 1] if host(url).end_with?("linkedin.com"))

    # The posting found at the same LinkedIn job, whichever form its link was kept in.
    def by_source(source)
      id = source && linkedin_id(source) or return
      Posting.includes(:company).where("posting_url ~ ?", "linkedin\\.com/jobs/view/([^/?#]*-)?#{id}([/?#]|$)").first
    end

    def by_link(company, url)
      key = link_key(url)
      company.postings.where.not(job_url: nil).find { |posting| link_key(posting.job_url) == key }
    end

    # A role on record by its title alone, only while it has no link of its own to tell it apart.
    def by_title(company, title)
      words = title_words(title)
      company.postings.where(job_url: nil).find { |posting| title_words(posting.role_title) == words }
    end

    def create_role!(company, own, title, location, source, check, note, actor)
      raise ArgumentError, "give its title: added without a check, nothing reads one from its page" if title.nil? && !check

      posting = company.postings.new(role_title: title || Posting::TITLE_PENDING, location: location.to_s.squish.presence,
                                     job_url: own.url, posting_url: source, tracking: "tracked")
      ApplicationRecord.transaction do
        posting.save!
        AuditEvent.record_write!(posting, actor: actor,
                                          reasoning: [ "Added by URL#{" #{Tracking.by(actor)}" unless actor == ACTOR}: #{own.url}" \
                                                       "#{" (found at #{source})" if source}.", note ].compact.join(" "))
      end
      Placed.new(posting: posting, created: true, note: title ? "#{title} tracked." : "Role tracked: its title is read from its own page.")
    end

    # A role already on record, chosen: tracked, with the links it lacked.
    def choose!(posting, own, source, note, actor)
      was = posting.tracking
      posting.job_url ||= own.url
      posting.posting_url ||= source unless source.nil? || Posting.where.not(id: posting.id).exists?(posting_url: source)
      posting.tracking = "tracked"
      if posting.changed?
        ApplicationRecord.transaction do
          posting.save!
          mark = was == "tracked" ? "Its links filled in." : "Tracked #{Tracking.by(actor)}."
          AuditEvent.record_write!(posting, actor: actor, reasoning: [ "#{mark} Added by URL: #{own.url}.", note ].compact.join(" "))
        end
      end
      chosen = { "tracked" => "is already tracked", "suggested" => "was suggested: now tracked",
                 "dismissed" => "was archived: tracked again" }.fetch(was)
      Placed.new(posting: posting, created: false, note: "#{posting.role_title} at #{posting.company.name} #{chosen}.")
    end

    # Mirrors workers/verifier/src/verifier/links.py link_key: a link compared as the role it names,
    # a board's other address (SAME_HOSTS) or a Workday page's language aside.
    def link_key(url)
      uri = URI.parse(url)
      host = uri.host.to_s.downcase.delete_prefix("www.")
      host = SAME_HOSTS.fetch(host, host)
      path = uri.path.to_s.chomp("/")
      path = path.sub(%r{\A/[a-z]{2}-[A-Z]{2}(?=/)}, "") if host.end_with?(".myworkdayjobs.com")
      path = path.sub(%r{(?<=/CandidateExperience/)[\w-]+(?=/sites/)}, "-") if host.end_with?(".oraclecloud.com")
      query = URI.decode_www_form(uri.query.to_s).reject { |name, _| name.downcase.start_with?(*TRACKING) }
      route = uri.fragment.to_s.start_with?("/", "!/") ? uri.fragment.chomp("/") : ""
      [ uri.scheme.to_s.downcase, host, path, URI.encode_www_form(query), route ].join("|")
    rescue URI::InvalidURIError, ArgumentError
      url
    end

    # A title's words, as matching compares them: case, accents, and punctuation aside, "Sr." spelled out.
    def title_words(title)
      I18n.transliterate(title.to_s).downcase.scan(/[a-z0-9]+/).map { |word| { "sr" => "senior", "jr" => "junior" }.fetch(word, word) }
    end

    # --- Addresses ---------------------------------------------------------------

    def web(text)
      url = text.match?(%r{\Ahttps?://}i) ? text : "https://#{text}"
      raise ArgumentError, "#{text.inspect} is not a web address or a domain" unless ResultContract.web_url?(url) && host(url).include?(".")

      url
    end

    def host(url) = URI.parse(url).host.to_s.downcase

    # The company's own domain from a host on its site: careers.acme.com is acme.com.
    def company_domain(host)
      labels = host.split(".")
      labels.shift while labels.size > 2 && SITE_LABELS.include?(labels.first)
      labels.join(".")
    end

    # A hosted careers site's own page for the company: acme.gupy.io, or apply.workable.com/acme.
    def hosted_site(url)
      labels = host(url).split(".")
      return "https://#{host(url)}/" if labels.size > 2 && !SITE_LABELS.include?(labels.first)

      first = URI.parse(url).path.split("/").compact_blank.first
      first ? "https://#{host(url)}/#{first}" : url
    end

    # The name a domain was registered under: brasil.fabrikam.com is fabrikam, acme.com.br is acme.
    def registered_name(domain)
      labels = domain.split(".")
      # A country's second level (com.br, co.uk) is part of the suffix, not the name.
      suffix = labels.size > 2 && labels.last.size == 2 && %w[com net org co gov edu ac].include?(labels[-2]) ? 2 : 1
      labels[-(suffix + 1)] || labels.first
    end

    # A name until the operator gives one: the board's, the hosted site's, or the domain's registered name.
    def guessed_name(url, board, domain)
      word =
        if board then board[1].split(/[.\/]/).first
        elsif domain then registered_name(domain)
        else
          labels = host(url).split(".")
          labels.size > 2 && !SITE_LABELS.include?(labels.first) ? labels.first : URI.parse(url).path.split("/").compact_blank.first
        end
      word.to_s.tr("-_", " ").split.map(&:capitalize).join(" ").presence || host(url)
    end
  end
end
