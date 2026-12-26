require "mail"
require "test_helpers/raw_server"

# An SMTP server on 127.0.0.1 that keeps the mails it takes. `answers` replaces its answer to a command:
# FakeSmtp.new("RCPT" => "550 5.1.1 No such user").
class FakeSmtp
  ANSWERS = { "EHLO" => "250-fake\r\n250 AUTH PLAIN", "HELO" => "250 fake", "AUTH" => "235 Signed in", "MAIL" => "250 OK", "RCPT" => "250 OK", "DATA" => "354 Go on", "." => "250 2.0.0 Queued as 4F2A", "QUIT" => "221 Bye" }

  attr_reader :mails

  def initialize(answers = {})
    @answers = ANSWERS.merge(answers)
    @mails = Queue.new
    @server = RawServer.new { serve it }
  end

  def port = @server.port
  def stop = @server.stop

  private
    def serve(client)
      client.write "220 fake\r\n"
      while line = client.gets
        command = line[/\A\w+/].to_s.upcase
        client.write "#{@answers.fetch(command, "502 No")}\r\n"
        take client if command == "DATA" && @answers["DATA"].start_with?("354")
        break if command == "QUIT"
      end
    end

    def take(client)
      data = +""
      while (line = client.gets) != ".\r\n"
        return if line.nil?
        data << line.delete_prefix(".")
      end
      @mails << Mail.new(data) if @answers["."].start_with?("2")
      client.write "#{@answers["."]}\r\n"
    end
end
