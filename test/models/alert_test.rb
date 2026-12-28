require "test_helper"

class AlertTest < ActiveSupport::TestCase
  # A mail server that takes a mail, or answers with an error. The block can do more than that.
  class MailServer
    class_attribute :answer

    attr_reader :settings

    def initialize(settings)
      @settings = settings
    end

    def deliver!(mail)
      answer.call(mail)
    end
  end

  setup do
    freeze_time
    @taken = []
    @project = projects(:main)
    @second = User.create!(email_address: "second@example.com")
    @project.memberships.create!(user: @second, admin: true)
    ActionMailer::Base.add_delivery_method :test_server, MailServer
    @method, AlertMailer.delivery_method = AlertMailer.delivery_method, :test_server
    MailServer.answer = method(:take)
  end

  teardown { AlertMailer.delivery_method = @method }

  test "each admin gets each alert once, and then its row is gone" do
    tell "one"
    tell "two"
    2.times { AlertJob.perform_now }

    assert_equal [ %w[ one one@example.com ], %w[ one second@example.com ], %w[ two one@example.com ],
      %w[ two second@example.com ] ], @taken
    assert_empty Alert.all
  end

  test "two jobs at once send no alert twice" do
    tell "one"
    MailServer.answer = ->(mail) do
      MailServer.answer = method(:take)
      Alert.deliver_all
      take mail
    end
    Alert.deliver_all

    assert_equal [ %w[ one second@example.com ], %w[ one one@example.com ] ], @taken
  end

  test "an alert goes again when postie was killed in the middle of it, once its claim is over" do
    tell "one"
    MailServer.answer = ->(_) { throw :killed }
    catch(:killed) { Alert.deliver_all }
    MailServer.answer = method(:take)

    AlertJob.perform_now
    assert_equal [ %w[ one second@example.com ] ], @taken

    travel Alert::CLAIMED_FOR
    AlertJob.perform_now
    assert_equal [ %w[ one second@example.com ], %w[ one one@example.com ] ], @taken
  end

  test "while the mail server does not answer, one alert is tried in a run, and each goes out once it answers" do
    tell "one"
    tell "two"
    tries = 0
    MailServer.answer = ->(_) { (tries += 1) && raise(Net::ReadTimeout) }
    AlertJob.perform_now
    assert_equal 1, tries

    MailServer.answer = method(:take)
    AlertJob.perform_now
    assert_equal [ %w[ one second@example.com ], %w[ two second@example.com ] ], @taken,
      "nobody hears of the second one before the first"

    travel Alert::CLAIMED_FOR
    AlertJob.perform_now
    assert_equal %w[ one two ], @taken.last(2).map(&:first)
    assert_empty Alert.all
  end

  test "postie gives up on an alert that no mail server took for a day, and at once when the server refuses it" do
    tell "one"
    MailServer.answer = ->(_) { raise Errno::ECONNREFUSED }
    AlertJob.perform_now
    assert_equal 2, Alert.count

    travel Alert::GIVE_UP_AFTER
    AlertJob.perform_now
    assert_empty Alert.all

    tell "two"
    MailServer.answer = ->(mail) { mail.to.sole == "one@example.com" ? raise(Net::SMTPFatalError, "550") : take(mail) }
    AlertJob.perform_now
    assert_equal [ %w[ two second@example.com ] ], @taken
    assert_empty Alert.all
  end

  test "whoever is no admin of the project any more gets none of its alerts" do
    left = @project.memberships.create!(user: User.create!(email_address: "left@example.com"), admin: true)
    tell "one"
    @second.memberships.sole.update!(admin: false)
    left.destroy!
    AlertJob.perform_now

    assert_equal [ %w[ one one@example.com ] ], @taken
  end

  private
    def tell(title)
      @project.alert(title:, sentences: [ "A sentence." ])
    end

    def take(mail)
      @taken << [ mail.subject, mail.to.sole ]
    end
end
