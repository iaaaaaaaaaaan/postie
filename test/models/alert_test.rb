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

    travel Alert::FIRST_WAIT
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
    assert_equal [ %w[ one second@example.com ], %w[ two one@example.com ], %w[ two second@example.com ] ], @taken

    travel Alert::FIRST_WAIT
    AlertJob.perform_now
    assert_equal %w[ one one@example.com ], @taken.last
    assert_empty Alert.all
  end

  test "nobody hears that something is over before they hear of it" do
    tell "it fails", about: "cause 1"
    tell "it is over", about: "cause 1"
    MailServer.answer = ->(_) { raise Net::SMTPServerBusy, "452 mailbox full" }
    AlertJob.perform_now
    MailServer.answer = method(:take)
    AlertJob.perform_now
    assert_equal [ [ "it fails", "second@example.com" ], [ "it is over", "second@example.com" ] ], @taken

    travel Alert::FIRST_WAIT
    AlertJob.perform_now
    assert_equal [ [ "it fails", "one@example.com" ], [ "it is over", "one@example.com" ] ], @taken.last(2)
  end

  test "a mail server that takes each mail and hangs up gets an alert five times in fifteen hours, and no more" do
    start = Time.current
    @second.memberships.sole.update!(admin: false)
    times = []
    MailServer.answer = ->(_) { times << (Time.current - start) && raise(EOFError) }
    tell "one"
    (24 * 6).times do
      AlertJob.perform_now
      travel 10.minutes
    end

    assert_equal [ 0, 10.minutes, 50.minutes, 210.minutes, 850.minutes ], times
    assert_empty Alert.all
  end

  test "an alert goes out once the password of the mail server is right, and none goes again to a wrong address" do
    MailServer.answer = ->(_) { raise Net::SMTPAuthenticationError, "535 authentication failed" }
    tell "one"
    AlertJob.perform_now
    assert_equal 2, Alert.count

    MailServer.answer = ->(mail) do
      mail.to.sole == "one@example.com" ? raise(Net::SMTPFatalError, "550 no such user") : take(mail)
    end
    travel Alert::FIRST_WAIT
    AlertJob.perform_now
    assert_equal [ %w[ one second@example.com ] ], @taken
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
    def tell(title, about: title)
      @project.alert(about:, title:, sentences: [ "A sentence." ])
    end

    def take(mail)
      @taken << [ mail.subject, mail.to.sole ]
    end
end
