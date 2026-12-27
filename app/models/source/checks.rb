# A sender can check the URL before it sends webhooks. Such a check is no event.
module Source::Checks
  extend ActiveSupport::Concern

  included do
    has_many :url_checks
  end

  # The last check by the sender of the source, or by any sender until postie knows which one sends.
  def standing_url_check
    url_checks.where({ kind: }.compact).newest_first.first
  end

  private
    def checked_by(webhook)
      kind = Source::Kind.checking(webhook)
      kind if sender.nil? || sender == kind
    end

    def answer_check(webhook, kind)
      transaction do
        answer = kind.answer_to_url_check(webhook)
        url_check = url_checks.create!(kind: kind.key, request_method: webhook.request_method, **answer)
        url_checks.newest_first.offset(UrlCheck::KEPT).delete_all
        url_check
      end
    end
end
