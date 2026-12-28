require "net/http"

# A sender that checked the URL of a source before it sent anything, and what postie answered. It is no event.
class UrlCheck < ApplicationRecord
  KEPT = 20
  LOST_AFTER = 10.minutes # longer than all tries of a ConfirmSubscriptionJob take
  TIMEOUTS = { open_timeout: 5, read_timeout: 10, write_timeout: 10 }

  class Unconfirmed < StandardError; end

  belongs_to :source
  delegate :project, to: :source, allow_nil: true

  # It has a token. postie visits it once, to say that the source wants what the sender has.
  encrypts :confirm_url

  after_create_commit :confirm_later, if: :confirm_url
  after_save_commit -> { OpenPages.refresh { project } }

  scope :newest_first, -> { order(id: :desc) }
  scope :confirming, -> { where.not(confirm_url: nil) }

  def self.recover
    confirming.where(updated_at: ...LOST_AFTER.ago).find_each do |url_check|
      url_check.touch
      url_check.confirm_later
    end
  end

  def sender
    Source::Kind.find(kind)
  end

  def confirm_later
    ConfirmSubscriptionJob.perform_later(id)
  end

  # Raises Unconfirmed when another try can help.
  def confirm
    uri = URI(confirm_url)
    response = Deadline.enforce { OutboundHttp.start(uri.host, uri.port, use_ssl: uri.scheme == "https", **TIMEOUTS) { |http| http.get(uri.request_uri) } }

    case response
    when Net::HTTPOK then settle passed: true, with: "postie confirmed it."
    when Net::HTTPServerError then raise Unconfirmed, "postie tried, and the answer was #{response.code}."
    else settle passed: false, with: "postie tried, and the answer was #{response.code}. Ask #{sender.title} to send the confirmation again."
    end
  rescue OutboundHttp::Refused => error
    settle passed: false, with: error.message
  rescue OutboundHttp::NotConnected, Timeout::Error, SystemCallError, IOError, OpenSSL::SSL::SSLError,
    Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Zlib::Error
    raise Unconfirmed, "postie tried, and got no answer."
  end

  def give_up_confirming(error)
    settle passed: false, with: "#{error.message} Ask #{sender.title} to send the confirmation again."
  end

  private
    def settle(passed:, with:)
      update!(passed:, note: "#{note} #{with}", confirm_url: nil)
    end
end
