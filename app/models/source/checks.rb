# The checks that a sender makes of the URL before it sends webhooks. Each kind says what its sender asks, and how to answer.
module Source::Checks
  extend ActiveSupport::Concern

  included { has_many :url_checks }

  # The last check of the URL by its sender, or by any sender until postie knows it.
  def standing_url_check
    url_checks.where({ kind: }.compact).newest_first.first
  end

  private
    # The kind whose check of the URL a webhook is, when this source answers it. A source that does not know its sender yet
    # answers each kind.
    def checked_by(webhook)
      kind = Source::Kind.checking(webhook)
      kind if sender.nil? || sender == kind
    end

    def answer_check(webhook, kind)
      transaction do
        answer = kind.handshake.answer(webhook)

        url_checks.create!(
          kind: kind.key, request_method: webhook.request_method, status: answer.status, passed: answer.passed?,
          note: answer.note, confirm_url: answer.confirm_url
        )
        url_checks.newest_first.offset(UrlCheck::KEPT).delete_all
        answer
      end
    end
end
