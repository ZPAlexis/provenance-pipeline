# One observation of a company's page by the verifier. Evidence, not a change:
# rows here are the provenance for what a check saw, so they are not themselves
# audited. What a check changes on a company or posting goes through
# AuditEvent.record_write! as usual. Since 4f a row may be what the operator's own
# AI assistant read of a page the app opened for it (purpose reading): audited as
# its save, being its own word, not the verifier's observation.
class PageCheck < ApplicationRecord
  belongs_to :company
  # The earlier read whose listings this check reused, its page's role links unchanged: since 4f the read that listed
  # them (by the app's AI or the operator's own AI assistant), never a reuse of it. Older rows may name a reuse.
  belongs_to :reused_from, class_name: "PageCheck", optional: true
  has_many :llm_calls, dependent: :destroy
  has_many :page_renders, dependent: :destroy # the page it left unread, rendered for the AI assistant to read (4f)

  # reading (4f): what a page lists, as the operator's own AI assistant read it from a page the app opened for it.
  PURPOSES = %w[resolution verification reading].freeze
  # How a page's listings were read by the LLM, or by the operator's own AI assistant (4f), or carried over from such a
  # read: what a reuse can start from.
  PAGE_READS = %w[render+llm assistant reused].freeze
  OUTCOMES = %w[ok blocked inaccessible error].freeze
  STEPS = %w[imported path_probe homepage homepage_link page_link ats_guess llm_link proposal].freeze

  validates :run_id, :url, :checked_at, presence: true
  validates :purpose, inclusion: { in: PURPOSES }
  validates :outcome, inclusion: { in: OUTCOMES }
  validates :step, inclusion: { in: STEPS }, allow_nil: true
  validates :listing_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  scope :yielding, -> { where(outcome: "ok").where("listing_count > 0") }

  # More reuses in a row than a page goes unread in full (14 days) ever makes.
  LONGEST_REUSE = 50

  # The read whose listings this check carries (4f): itself, or, for a reuse, followed back through reuses of reuses
  # to the read that listed them (found 2026-11-30: a reuse of a reuse named the reuse, so a page your AI assistant
  # read, or its cost by the app's AI, was lost by the second check after it).
  def source_read
    read = self
    LONGEST_REUSE.times do
      break unless read.read_via == "reused" && read.reused_from

      read = read.reused_from
    end
    read
  end
end
