module ProvenanceMcp
  module Prompts
    # Adding by link from the attachment menu (4g step 3): a company, or a role and its company, added on the operator's
    # word by its link, checked free, then weighed in full by the client on their subscription: the role's ATS fit (its
    # must-haves read one by one) and Background fit, and the company's review with its sources, each saved.
    class AddByLink < Prompt
      prompt_name "add_by_link"
      title "Add by link"
      description "A role (and its company) or a company, added by its link on your word, checked free, then weighed in " \
                  "full: the role's ATS and Background fit, and the company's review with its sources, each saved. No API credit."
      arguments [ MCP::Prompt::Argument.new(name: "link", title: "Its link", required: true,
                                            description: "The role's own page or ATS posting; or the company's domain, careers page or ATS board"),
                  MCP::Prompt::Argument.new(name: "what", title: "A role or a company",
                                            description: "Optional: company, to add a company alone (a role unless said)"),
                  MCP::Prompt::Argument.new(name: "reason", title: "Why",
                                            description: "Optional: your reason, for the record (asked for when left out)") ]

      class << self
        def compose(link: nil, what: nil, reason: nil, **)
          return "Give the link: the role's own page or ATS posting, or the company's domain, careers page or ATS board." if link.to_s.strip.empty?

          role = what.to_s.strip.downcase != "company"
          [ <<~TEXT.strip, (role ? ROLE : COMPANY), FINALLY ].join("\n")
            Add this #{role ? 'role, and its company with it,' : 'company'} by its link, on my word: #{link.to_s.strip}
            #{reason.to_s.strip.present? ? "My reason: #{reason.to_s.strip}" : 'Ask me for my reason first: it goes on the record.'}
            1. Call add_by_link (what: #{role ? 'role' : 'company'}) with the link and my reason. If the link is a job board's
               (LinkedIn, Indeed), never open it: ask me for the employer's own page, and give the job board's link as found_at.
               If it says the company is archived, ask me before adding it again with track_again.
          TEXT
        end
      end

      ROLE = <<~TEXT.strip
           A role needs its title as its page shows it, unless its link is on an ATS board (read from the board, free):
           read the title from its page with your own web tools, or ask me.
        2. Read what it answers: what was added, what the free check found, and any careers page left to read (read it
           with read_careers_page and save_page_listings only if I want the listing now).
        3. Weigh the role with get_roles_to_weigh (its id) by the rules it gives, two ways, reading its must-haves one by
           one: the ATS fit from my resume alone, and the Background fit when my background is saved; save it with
           save_fit_score. Then review the company: get_company_preferences, research it on the open web with sources,
           and save it with save_company_review. Skip what the answer says can't be weighed, and tell me why.
        4. Tell me what was added and what the check found; the role's ATS fit and Background fit, each with why in a
           line, and any must-have I'd likely be screened out on; and the company's fit with its sources. Separate
           scores, never merged.
      TEXT
      COMPANY = <<~TEXT.strip
           A careers page I give for it is watched as given (page), never in place of one watched.
        2. Read what it answers: what was added, and what its board read or the free check found.
        3. Review the company: get_company_preferences, research it on the open web with sources, and save it with
           save_company_review. Skip it if the answer says no company preferences are saved, and tell me.
        4. Tell me what was added, what was found, and the company's fit with its sources.
      TEXT
      FINALLY = "Nothing here spends API credit, tracks anything I didn't ask for, or sends anything.".freeze
    end
  end
end
