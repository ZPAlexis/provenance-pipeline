module Verifier
  # How the operator's own AI assistant reads careers pages, beside the app's own AI (4f step 6): each page it read,
  # against the app's AI's latest read of the same page before it, from the record alone. Free, and counts only: what
  # was read is never printed.
  #
  # A page a free check leaves to the assistant is mostly one whose role links changed since the app's AI read it, so
  # the two reads may be of two versions of the page. Each pair says whether the page's text was the same at both
  # (its content hash): only those pairs measure the reading alone; the rest mix reading with the page's own changes.
  module ReadComparison
    Pair = Data.define(:read, :earlier, :same_text, :both, :only_earlier, :only_assistant, :titles_differ, :flags_differ) do
      def roles = both + only_earlier + only_assistant

      def days_apart = ((read.checked_at - earlier.checked_at) / 1.day).round
    end

    Totals = Data.define(:pages, :both, :only_earlier, :only_assistant, :titles_differ, :flags_differ) do
      def roles = both + only_earlier + only_assistant

      # Of every role either read found, the share both found: nil with none to go on.
      def agreement = (both.fdiv(roles) if roles.positive?)
    end

    # What a page says of its list, as either reader reports it.
    FLAGS = %i[listings_incomplete explicit_no_openings many_employers single_job_posting stated_total].freeze

    module_function

    # Each page the assistant read with an earlier read by the app's AI, oldest first; `since`, a day to start from.
    def pairs(since: nil)
      reads = PageCheck.where(purpose: "reading", read_via: "assistant", outcome: "ok").order(:checked_at).includes(:company)
      reads = reads.where(checked_at: since..) if since
      reads.filter_map do |read|
        earlier = read.company.page_checks.where(read_via: "render+llm", outcome: "ok", url: [ read.url, read.final_url ].compact.uniq)
                      .where(checked_at: ...read.checked_at).order(checked_at: :desc).first
        compare(read, earlier) if earlier
      end
    end

    def compare(read, earlier)
      mine = keyed(read.listings)
      theirs = keyed(earlier.listings)
      both = mine.keys & theirs.keys
      flags = FLAGS.reject { |flag| read.public_send(flag) == earlier.public_send(flag) }
      flags << :next_page if read.next_page_url.present? != earlier.next_page_url.present?
      Pair.new(read:, earlier:, same_text: read.content_hash.present? && read.content_hash == earlier.content_hash,
               both: both.size, only_earlier: (theirs.keys - mine.keys).size, only_assistant: (mine.keys - theirs.keys).size,
               titles_differ: both.count { |key| Capture.title_words(mine[key]["title"]) != Capture.title_words(theirs[key]["title"]) },
               flags_differ: flags)
    end

    def totals(pairs)
      Totals.new(pages: pairs.size, both: pairs.sum(&:both), only_earlier: pairs.sum(&:only_earlier),
                 only_assistant: pairs.sum(&:only_assistant), titles_differ: pairs.sum(&:titles_differ),
                 flags_differ: pairs.count { |pair| pair.flags_differ.any? })
    end

    # A role as either read names it: its link, as matching compares links, else its title's words.
    def keyed(listings)
      Array(listings).to_h do |listing|
        url = listing["url"].presence
        [ url ? "link:#{Capture.link_key(url)}" : "title:#{Capture.title_words(listing['title']).join(' ')}", listing ]
      end
    end
  end
end
