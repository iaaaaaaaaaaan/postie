require "test_helpers/fake_slack"

# A postie as bin/dev runs it, with databases of its own, the owner that db/seeds.rb creates, and a stand-in for Slack.
class RunningPostie
  OWNER_EMAIL = "admin@example.com"
  OWNER_PASSWORD = "postie-development"
  DATABASE_SERVER = URI(ENV.fetch("DATABASE_URL", "postgres://postgres:postgres@localhost:5433"))

  attr_reader :url, :slack

  def initialize
    at_exit { stop } # An interrupted run has no teardown.
    @name = "#{ActiveRecord::Base.connection_db_config.database}_#{SecureRandom.hex(4)}" # beside the database of the tests
    @directory = Dir.mktmpdir(@name)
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
      drop_databases
      FileUtils.remove_entry @directory
      @stopped = true
    end
  end

  def log = "#{@directory}/server.log"

  # Makes all that it has a day older. Until then a new postie shows its first message above everything else. Its jobs have ended by
  # then too: one that waits for the next turn of a destination would not find that turn any more.
  def wait_a_day
    database = connect_to(@name)
    Timeout.timeout(10) { sleep 0.1 until database.exec("SELECT FROM destinations WHERE next_turn_at IS NOT NULL").none? }
    times = database.exec("SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = 'public' AND data_type LIKE 'timestamp%'")
    times.group_by { it["table_name"] }.each do |table, columns|
      database.exec "UPDATE #{table} SET #{columns.map { "#{it["column_name"]} = #{it["column_name"]} - interval '1 day'" }.join(", ")}"
    end
  ensure
    database&.close
  end

  private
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
        "RAILS_ENV" => "development", "PORT" => @port.to_s, "LETTERS_LOCATION" => "#{@directory}/letters", "OIDC_ISSUER" => nil, "PRIMARY_DATABASE_URL" => nil,
        "DATABASE_URL" => url_of(@name), "QUEUE_DATABASE_URL" => url_of("#{@name}_queue"), "CABLE_DATABASE_URL" => url_of("#{@name}_cable"),
        "POSTIE_OWNER_EMAIL" => OWNER_EMAIL, "POSTIE_OWNER_PASSWORD" => OWNER_PASSWORD
      }
    end

    def url_of(database) = DATABASE_SERVER.dup.tap { it.path = "/#{database}" }.to_s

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

    def connect_to(database)
      user, password = [ DATABASE_SERVER.user, DATABASE_SERVER.password ].map { it && URI.decode_uri_component(it) }
      PG.connect({ host: DATABASE_SERVER.hostname, port: DATABASE_SERVER.port || 5433, user:, password:, dbname: database, gssencmode: "disable" }.compact) # The port of config/database.yml
    end

    def databases = [ @name, "#{@name}_queue", "#{@name}_cable" ]

    def drop_databases
      connection = connect_to("postgres")
      databases.each { connection.exec "DROP DATABASE IF EXISTS #{connection.quote_ident(it)} WITH (FORCE)" }
    ensure
      connection&.close
    end

    def fail_with(reason)
      raise "#{reason}:\n#{File.readlines(log).grep_v(/\A\s+from /).last(30).join}"
    ensure
      stop
    end
end
