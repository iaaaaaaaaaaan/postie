module Source::Checks
  extend ActiveSupport::Concern

  included do
    has_many :url_checks
  end

  def standing_url_check
    url_checks_of_sender.newest_first.first
  end

  def another_sender_that_seems_to_check
    lately = refused_requests.kept.newest_first.limit(5).pluck(:check_of)
    kind = Source::Kind.find(lately.compact.first)
    kind unless kind == sender
  end

  private
    def url_checks_of_sender
      if sender
        url_checks.where(kind:)
      else
        url_checks
      end
    end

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
