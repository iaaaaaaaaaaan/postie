require "test_helpers/fake_slack"

# A postie as bin/dev runs it, with databases of its own, the owner that db/seeds.rb creates, and a stand-in for Slack.
class RunningPostie
  OWNER_EMAIL = "admin@example.com"
  OWNER_PASSWORD = "postie-development"

  attr_reader :url, :slack

  def initialize
    at_exit { stop } # An interrupted run has no teardown.
    @directory = Dir.mktmpdir("postie")
    @slack = FakeSlack.new
    @port = Addrinfo.tcp("127.0.0.1", 0).bind { it.local_address.ip_port }
    @url = "http://127.0.0.1:#{@port}"

    start "db:prepare"
    Process.wait(@process) && $?.success? || fail_with("bin/rails db:prepare failed")
    start_server
  end

  def stop
    uninterrupted do
      next if @stopped

      stop_process if @process
      @slack&.stop
      FileUtils.remove_entry @directory
      @stopped = true
    end
  end

  def log = "#{@directory}/server.log"

  # Makes all that it has a day older. Until then a new postie shows its first message above everything else. Its jobs have ended by
  # then too: one that waits for the next turn of a destination would not find that turn any more.
  def wait_a_day
    in_database do |database|
      Timeout.timeout(10) { sleep 0.1 until database.execute("SELECT 1 FROM destinations WHERE next_turn_at IS NOT NULL").none? }
      times = database.execute(<<~SQL)
        SELECT tables.name, columns.name FROM sqlite_schema AS tables, pragma_table_info(tables.name) AS columns
        WHERE tables.type = 'table' AND columns.type LIKE 'datetime%'
      SQL
      times.each do |table, column|
        database.execute "UPDATE #{table} SET #{column} = datetime(#{column}, '-1 day') || substr(#{column}, 20)"
      end
    end
  end

  private
    def in_database
      database = SQLite3::Database.new(database_file("primary"))
      database.busy_timeout = 5_000
      yield database
    ensure
      database&.close
    end

    def start_server
      start "server", "--binding=127.0.0.1", "--pid=#{@directory}/server.pid"
      wait_until_up
    end

    # Each command leads a process group, so what it forks, as the job workers, ends with it.
    def start(*command)
      @process = spawn(environment, *rails, *command, [ :out, :err ] => [ log, "a" ], pgroup: true, chdir: Rails.root.to_s)
    end

    def rails = [ "bin/rails" ]

    def stop_process
      Process.kill :TERM, @process
      100.times { Process.wait(@process, Process::WNOHANG) ? break : sleep(0.1) }
      Process.kill :KILL, -@process
    rescue Errno::ESRCH, Errno::ECHILD
      # All of it is gone.
    end

    def uninterrupted
      handlers = %w[ INT TERM HUP ].to_h { [ it, trap(it, "IGNORE") ] }
      yield
    ensure
      handlers.each { |signal, handler| trap signal, handler }
    end

    def environment
      {
        "RAILS_ENV" => "development", "PORT" => @port.to_s, "LETTERS_LOCATION" => "#{@directory}/letters", "OIDC_ISSUER" => nil,
        **%w[ primary queue cable cache ].to_h { |name| [ "#{name.upcase}_DATABASE_URL", "sqlite3:#{database_file(name)}" ] },
        "POSTIE_OWNER_EMAIL" => OWNER_EMAIL, "POSTIE_OWNER_PASSWORD" => OWNER_PASSWORD
      }
    end

    def database_file(name)
      "#{@directory}/#{name}.sqlite3"
    end

    def wait_until_up
      600.times do
        return if up?
        fail_with "The server stopped" if Process.wait(@process, Process::WNOHANG)
        sleep 0.1
      end
      fail_with "The server did not answer in a minute"
    end

    def up?
      Net::HTTP.get_response(URI("#{url}/up")).is_a?(Net::HTTPOK)
    rescue SystemCallError
      false
    end

    def fail_with(reason)
      raise "#{reason}:\n#{File.readlines(log).grep_v(/\A\s+from /).last(30).join}"
    ensure
      stop
    end
end
