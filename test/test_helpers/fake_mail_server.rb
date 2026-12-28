require "test_helpers/raw_server"

# An SMTP server that answers as it should, and keeps the subject of each mail. The block gets each command before the
# answer to it, and can wait.
class FakeMailServer < RawServer
  attr_reader :subjects

  def initialize(&before_answer)
    @subjects = []
    super() { |client| talk_to(client, before_answer) }
  end

  private
    def talk_to(client, before_answer)
      answer = ->(command, words) do
        before_answer&.call(command)
        client.write("#{words}\r\n")
      end

      answer.call "CONNECT", "220 fake"
      while line = client.gets
        case command = line[/\A\w+/].upcase
        when "DATA"
          answer.call command, "354 Go on"
          take_mail_from client
          answer.call "END OF DATA", "250 Queued"
        when "QUIT"
          answer.call command, "221 Bye"
        else
          answer.call command, "250 OK"
        end
      end
    end

    def take_mail_from(client)
      lines = []
      while (line = client.gets) != ".\r\n"
        lines << line
      end
      @subjects << lines.join[/^Subject: (.*)\r$/, 1]
    end
end
