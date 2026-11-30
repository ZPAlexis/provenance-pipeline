module ProvenanceMcp
  module Tools
    # What a careers page lists, as the operator's own AI assistant read it (4f step 4), from a page the app opened for it
    # (read_careers_page). Checked against that page as it was opened, then saved as the assistant's, under a credential
    # for this one call holding page_reads:write: evidence, never a verdict. The free check that follows, asked for by the
    # assistant and run by the verifier with no AI anywhere, opens the page again; while its role links are still the ones
    # saved, the app's own matching records the verdicts from the read, as from any earlier read it reuses.
    class SavePageListings < SaveTool
      tool_name "save_page_listings"
      title "Save what a careers page lists"
      description "Saves what a careers page lists, as you read it with read_careers_page, by the rules get_pages_to_read " \
                  "gives: each role with its title as the page shows it, and its own link by number. Checked against the " \
                  "page as it was opened (every link one of its links, every title on it), then saved as yours. The app " \
                  "then checks the company free, no AI anywhere, and its own matching records the verdicts from your read " \
                  "while the page still links to the roles you saved. Save only pages the operator asked you to read."
      scopes "page_reads:write"
      # The worker's WorkMode and EmploymentType, written out: a tool's file loads before Rails boots (a spec keeps them in
      # step with workers/verifier/src/verifier/contract.py).
      WORK_MODES = %w[remote hybrid onsite unknown].freeze
      EMPLOYMENT_TYPES = %w[full_time part_time contract internship temporary unknown].freeze
      # What the page says of its list, as the reading rules ask it.
      PAGE_FLAGS = %i[shows_job_listings explicit_no_openings listings_incomplete many_employers many_employers_kind
                      single_job_posting stated_total next_page].freeze
      # The page opened again no longer links to the roles saved: nothing recorded from the read.
      CHANGED = "Its role links are no longer the ones you saved (the page changed since it was opened, or a role was left " \
                "out or added), so no verdict came from your read. Open it again with read_careers_page and read it anew.".freeze
      input_schema(
        properties: {
          page: { type: "string", description: "Its page id, as read_careers_page gave it" },
          listings: {
            type: "array", description: "Each open role the page lists, once",
            items: {
              type: "object",
              properties: {
                title: { type: "string", description: "Exactly as the page shows it" },
                location: { type: "string" },
                link: { type: "integer", description: "The number of the role's own link, [n] in the page's links; none when it has none" },
                work_mode: { type: "string", enum: WORK_MODES },
                department: { type: "string" },
                employment_type: { type: "string", enum: EMPLOYMENT_TYPES }
              },
              required: [ "title" ]
            }
          },
          shows_job_listings: { type: "boolean" },
          explicit_no_openings: { type: "boolean" },
          listings_incomplete: { type: "boolean" },
          many_employers: { type: "boolean" },
          many_employers_kind: { type: "string", enum: %w[recruiter job_board] },
          single_job_posting: { type: "boolean" },
          stated_total: { type: "integer", description: "The total the page itself states; none when it states none" },
          next_page: { type: "integer", description: "The number of the link to the list's next page; none when it doesn't go on" },
          notes: { type: "string", description: "One or two plain sentences on what the page showed" },
          model: { type: "string", description: "The model you are, as you know it" }
        },
        required: %w[page listings shows_job_listings explicit_no_openings listings_incomplete many_employers single_job_posting
                     notes model]
      )

      class << self
        # The read and the free check's request are the assistant's writes; the check itself is the verifier's, under its
        # own credential, run after them.
        def call(server_context: nil, **arguments)
          ProvenanceMcp.ready!
          guarded { answer(**arguments) }
        end

        def answer(page:, listings:, notes:, model:, **flags)
          check = PageCheck.includes(:company).find_by(id: page.to_s.strip) if page.to_s.strip.match?(Lookup::UUID)
          render = check && Verifier::PageRenders.newest(check)
          raise Refusal, "No page opened by that id: read it with read_careers_page first (its page id, from get_pages_to_read)." unless render

          CheckRun.abandon_stale!
          read, run = as_assistant do
            saved = Verifier::AssistantReads.save!(render, listings: listings, page: flags.slice(*PAGE_FLAGS).transform_keys(&:to_sym),
                                                           notes: notes, reported_model: model)
            [ saved, Verifier::AssistantReads.recheck!(check.company) ]
          end
          CheckNowJob.perform_now(run) if run
          said(check.company, read, run&.reload)
        end

        private

        def said(company, read, run)
          saved = "Saved #{read.listing_count} #{'role'.pluralize(read.listing_count)} from #{company.name}'s page as yours, checked against the page."
          return ProvenanceMcp.text(saved, "A check of #{company.name}, or of all tracked companies, is under way: the next check uses your read.") unless run
          return ProvenanceMcp.text(saved, "The check after it didn't finish (#{run.failure || run.error}): the next check uses your read.") if run.failed?

          checks = company.page_checks.where(run_id: run.run_id, purpose: "verification").order(:created_at, :id).to_a
          left = Verifier::PagesToRead.list([ company ])
          ProvenanceMcp.text(
            saved,
            (CHANGED if checks.any? { |done| done.url == read.url && done.reason == Verifier::PagesToRead::NEEDS_READING }),
            "The app's free check of #{company.name}, after it (between markers, the record's text):",
            Writing.fence("record", run.summary),
            (goes_on(left) if left.any?)
          )
        end

        def goes_on(left)
          "Still to read at this company: " + left.map { |page| "#{page.url} (page id #{page.page_check_id})" }.join(", ") +
            ". Read each with read_careers_page, then save it here; the list is whole only once every page of it is read."
        end
      end
    end
  end
end
