require "test_helper"
require "test_helpers/production_boot"

class ProductionInboundMailTest < ActiveSupport::TestCase
  include ProductionBoot

  MAIL = { "INBOUND_MAIL_INGRESS" => "relay", "INBOUND_MAIL_DOMAIN" => "In.Example.com" }
  SCRIPT = "puts({ ingress: ActionMailbox.ingress, domain: Rails.configuration.x.inbound_mail.domain }.to_json)"

  test "no source gets mail without INBOUND_MAIL_INGRESS" do
    assert_equal({ "ingress" => nil, "domain" => nil }, start(MAIL.transform_values { nil }))
  end

  test "postie takes mail for INBOUND_MAIL_DOMAIN from INBOUND_MAIL_INGRESS" do
    assert_equal({ "ingress" => "relay", "domain" => "in.example.com" }, start(credentials: { ingress_password: "a password" }))
    assert_equal "mailgun", start({ "INBOUND_MAIL_INGRESS" => "mailgun" }, credentials: { mailgun_signing_key: "a key" })["ingress"]
  end

  test "postie does not start with a part of it" do
    {
      "INBOUND_MAIL_DOMAIN" => [ { "INBOUND_MAIL_DOMAIN" => nil }, { ingress_password: "a password" } ],
      "INBOUND_MAIL_INGRESS must be relay, mailgun, mandrill, postmark, or sendgrid." => [ { "INBOUND_MAIL_INGRESS" => "carrier_pigeon" }, { ingress_password: "a password" } ],
      "INBOUND_MAIL_INGRESS needs action_mailbox.ingress_password in the credentials." => [ {}, { ingress_password: "" } ],
      "INBOUND_MAIL_INGRESS needs action_mailbox.mandrill_api_key in the credentials." => [ { "INBOUND_MAIL_INGRESS" => "mandrill" }, { ingress_password: "a password" } ]
    }.each do |message, (variables, action_mailbox)|
      output, status = boot(SCRIPT, { **MAIL, **variables }, credentials: { action_mailbox: })

      assert_not status.success?, message
      assert_match message, output
    end
  end

  private
    def start(variables = {}, credentials: {})
      output, status = boot(SCRIPT, { **MAIL, **variables }, credentials: { action_mailbox: credentials })
      assert status.success?, output

      JSON.parse(output.lines.last)
    end
end
