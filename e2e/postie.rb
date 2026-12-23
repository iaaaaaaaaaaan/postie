require "fileutils"
require "net/http"
require "pg"
require "securerandom"
require "socket"
require "tmpdir"
require "uri"
require_relative "../test/test_helpers/fake_slack"

# A postie as bin/dev runs it, with databases of its own, the owner that db/seeds.rb creates, and a stand-in for Slack.
class Postie
  OWNER_EMAIL = "admin@example.com"
  OWNER_PASSWORD = "postie-development"
  DATABASE_SERVER = URI(ENV.fetch("DATABASE_URL", "postgres://postgres:postgres@localhost:5433"))

  attr_reader :url, :slack

  def initialize
    at_exit { stop } # An interrupted run has no teardown.
    @name = "postie_e2e_#{SecureRandom.hex(4)}"
    @directory = Dir.mktmpdir(@name)
    @slack = FakeSlack.new
    @port = Addrinfo.tcp("127.0.0.1", 0).bind { it.local_address.ip_port }
    @url = "http://127.0.0.1:#{@port}"

    start "db:prepare"
    Process.wait(@process) && $?.success? || fail_with("bin/rails db:prepare failed")
    start "server", "--binding=127.0.0.1", "--pid=#{@directory}/server.pid"
    wait_until_up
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

  private
    # Each command leads a process group, so what it forks, as the job workers, ends with it.
    def start(*command)
      @process = spawn(environment, "bin/rails", *command, [ :out, :err ] => [ log, "a" ], pgroup: true)
    end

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

    def drop_databases
      user, password = [ DATABASE_SERVER.user, DATABASE_SERVER.password ].map { it && URI.decode_uri_component(it) }
      connection = PG.connect({ host: DATABASE_SERVER.hostname, port: DATABASE_SERVER.port || 5433, user:, password:, dbname: "postgres", gssencmode: "disable" }.compact) # The port of config/database.yml
      [ @name, "#{@name}_queue", "#{@name}_cable" ].each { connection.exec "DROP DATABASE IF EXISTS #{it} WITH (FORCE)" }
    ensure
      connection&.close
    end

    def fail_with(reason)
      raise "#{reason}:\n#{File.readlines(log).grep_v(/\A\s+from /).last(30).join}"
    end
end
