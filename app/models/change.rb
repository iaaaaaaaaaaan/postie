# One change of the setup, as Recorded writes it. It keeps the names of the person and of the thing, because both can be
# gone by the time that somebody reads it. Its details have what each column was and is, or null for one whose values
# postie does not keep.
class Change < ApplicationRecord
  include Undoable

  KEPT_FOR = 1.year
  KEPT = 50_000
  PAGE = 50

  # What the details have beside the columns, for whoever reads them.
  NOTES = %w[ connections names type ]

  # What it means that a column got a value, or lost it.
  SWITCHES = {
    "project_id" => [ "added the user", "removed the user" ],
    "admin" => [ "gave admin rights to", "took admin rights from" ],
    "owner" => [ "gave the ownership of postie to" ],
    "paused_at" => %w[ paused resumed ],
    "deactivated_at" => %w[ deactivated reactivated ],
    "active_at_provider" => %w[ activated deactivated ],
    "signature_check" => [ "turned on signature checks for", "turned off signature checks for" ]
  }

  # The first of these that changed gives its words to the change.
  WORDS = {
    "kind" => "changed the kind of",
    "signature_check" => "changed the signature check of",
    "token" => "replaced the URL of",
    "signing_secret" => "replaced the signing secret of",
    "config.signing_secret" => "replaced the signing secret of",
    "old_url" => "stopped the old URL of",
    "old_secret" => "stopped the old secret of",
    "source_id" => "changed the source of",
    "destination_id" => "changed the destination of",
    "transform" => "changed the message of",
    "oidc_subject" => "linked SSO to",
    "password_digest" => "changed the password of",
    "email_address" => "changed the email address of",
    "alert_destination_id" => "changed the alerts of",
    "name" => "renamed"
  }

  belongs_to :project, optional: true
  belongs_to :subject, polymorphic: true, optional: true

  enum :action, %w[ created updated ].index_by(&:itself)

  scope :newest_first, -> { order(id: :desc) }

  class << self
    def record(subject, action, details = {}, project_id = subject.try(:project_id))
      create!(
        project_id:,
        subject:,
        subject_name: subject.name_in_log,
        action:,
        details:,
        actor_name: Current.actor_name
      )
    end

    # Of one thing with its connections, as "source:1", or of all of a kind, as "source".
    def at(place)
      type, id = place.split(":", 2)
      of_kind = where(subject_type: type.classify)

      if id.nil?
        of_kind
      elsif type.in?(%w[ source destination ])
        of_kind.where(subject_id: id).or(where(subject: Connection.staying.where("#{type}_id": id)))
      else
        of_kind.where(subject_id: id)
      end
    end

    def last_name_of(type, id)
      newest_first.where(subject_type: type, subject_id: id).pick(:subject_name)
    end

    def expire
      where(created_at: ...KEPT_FOR.ago).delete_all
      newest_first.offset(KEPT).delete_all
    end
  end

  def columns
    details.except(*NOTES)
  end

  # As in "mina@example.com renamed github".
  def did
    if created?
      "added the #{thing}"
    elsif deletion?
      "deleted the #{thing}"
    elsif columns.key?("deletes_at")
      "restored the #{thing}"
    else
      switched || WORDS[column_in_words] || "changed the setup of"
    end
  end

  def sentence
    "#{actor_name} #{did} #{subject_name}"
  end

  def resumed?
    columns.key?("paused_at") && columns["paused_at"].last.nil?
  end

  # The column that the words are about.
  def column_in_words
    [ *SWITCHES.keys, *WORDS.keys ].find { |column| columns.key?(column) }
  end

  # The columns of which there is more to say than the words do.
  def rest
    columns.reject do |column, values|
      column == "deletes_at" || (column == column_in_words && (values.nil? || switched.present?))
    end
  end

  private
    def thing
      subject_type.downcase
    end

    def switched
      on, off = SWITCHES[column_in_words]
      was, is = columns[column_in_words]

      if !is
        off
      elsif !was
        on
      end
    end
end
