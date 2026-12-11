class AuditEvent < ApplicationRecord
  belongs_to :target, polymorphic: true, optional: true
  # The credential an agent wrote under (1.3); none for the operator or a system grant.
  belongs_to :credential, class_name: "AgentCredential", optional: true, inverse_of: :audit_events

  validates :actor, presence: true
  validates :action, presence: true

  before_validation :default_occurred_at, on: :create

  scope :by_actor, ->(actor) { where(actor: actor) }
  scope :by_agents, -> { where("actor LIKE ?", "agent:%") }
  scope :recent, ->(since = 24.hours.ago) { where(occurred_at: since..) }

  # The target reference already carries the id, and occurred_at the time.
  UNTRACKED_ATTRIBUTES = %w[id created_at updated_at].freeze

  # The one human operator. Their writes need no credential: the app is local and single-user, with no login.
  OPERATOR = "human:operator".freeze
  # The operator's own AI assistant, through the MCP server (2d), each save under a credential for that call.
  ASSISTANT = "agent:assistant".freeze

  scope :denied, -> { where(action: "denied") }

  # Every write to the system records who made it, under which credential, what changed, and why.
  def self.record!(actor:, action:, target: nil, changes_made: {}, model_version: nil, reasoning: nil)
    create!(
      actor: actor,
      action: action,
      target: target,
      changes_made: changes_made,
      model_version: model_version,
      reasoning: reasoning,
      credential: Authority.credential,
      occurred_at: Time.current
    )
  end

  # Records the save just made to `record` as a create or an update.
  #
  # changes_made holds { attribute => [before, after] } for everything the save
  # set, so creates and updates share one shape and one attribute's history is
  # a single query. A create snapshots every attribute it set, column defaults
  # included. JSONB hashes are diffed key by key: an overwrite keeps the value
  # it replaced, and no event carries a whole blob twice.
  #
  # `digest` names what the event holds by a hash alone, as "attribute" or "attribute.key" (a key of a JSONB
  # attribute): text that is the operator's own business, such as why a company may fit them (4b), kept off this log,
  # which can never be edited, as a contact's details and the resume are.
  #
  # Returns nil when the save changed nothing — no write, no event.
  def self.record_write!(record, actor:, reasoning: nil, model_version: nil, digest: [])
    created = record.previously_new_record?
    changes = digested(diff(created ? record.attributes.transform_values { |value| [ nil, value ] } : record.saved_changes), digest)
    return if changes.empty?

    record!(
      actor: actor,
      action: created ? "create" : "update",
      target: record,
      changes_made: changes,
      model_version: model_version,
      reasoning: reasoning
    )
  end

  # Records `record` as it is about to be deleted: every attribute it held, as
  # [value, nil], so its whole history stays readable once the row is gone.
  def self.record_destroy!(record, actor:, reasoning: nil, model_version: nil)
    record!(
      actor: actor,
      action: "destroy",
      target: record,
      changes_made: diff(record.attributes.transform_values { |value| [ value, nil ] }),
      model_version: model_version,
      reasoning: reasoning
    )
  end

  def self.diff(changes)
    changes.except(*UNTRACKED_ATTRIBUTES).each_with_object({}) do |(attribute, (before, after)), acc|
      next if before == after

      change = before.is_a?(Hash) || after.is_a?(Hash) ? diff_hash(before || {}, after || {}) : [ before, after ]
      acc[attribute] = change unless change.empty?
    end
  end

  def self.diff_hash(before, after)
    (before.keys | after.keys).each_with_object({}) do |key, acc|
      acc[key] = [ before[key], after[key] ] unless before[key] == after[key]
    end
  end

  def self.digested(changes, fields)
    fields.each do |field|
      attribute, key = field.split(".", 2)
      pair = key ? changes.dig(attribute, key) : changes[attribute]
      next unless pair

      hashed = pair.map { |value| Resume.digest(value.is_a?(Array) ? value.join("\n") : value) if value.present? }
      key ? changes[attribute][key] = hashed : changes[attribute] = hashed
    end
    changes
  end

  private_class_method :diff, :diff_hash, :digested

  private

  def default_occurred_at
    self.occurred_at ||= Time.current
  end
end
