require "test_helpers/running_postie"
require "test_helpers/production_boot"

# A postie in production mode with its jobs in the web server, as README.md starts it, that can be killed and started again.
# It has the default threads and processes, whatever the shell of the tests sets.
class ProductionPostie < RunningPostie
  include ProductionBoot

  def initialize(database_server: DATABASE_SERVER)
    @database_server = database_server
    super()
  end

  # Makes a source that sends each event as it is to this URL, and gives the URL for its webhooks.
  def connect(url)
    ask <<~RUBY
      source = Source.create!(name: "To #{url}", kind: "generic")
      Connection.create!(source:, destination: Destination::Http.create!(name: "#{url}", url: "#{url}"), transform: Transform.starter("http"))
      puts Rails.application.routes.url_helpers.hook_url(source.token)
    RUBY
  end

  # What a script of the console prints last.
  def ask(script)
    output, status = Open3.capture2e(environment, *rails, "runner", script, chdir: Rails.root.to_s)
    status.success? ? output.lines.last.chomp : raise(output)
  end

  def kill
    Process.kill :KILL, -@process
    Process.wait @process
  end

  def start_again = start_server

  def kill_worker
    Process.kill :KILL, worker.fetch(:pid)
  end

  # The memory of all its processes together, in MiB. What they share counts for each.
  def memory
    processes.sum { it[:kilobytes] } / 1024
  end

  private
    # Its first job process is there a moment after its first page.
    def wait_until_up
      super
      Timeout.timeout(60) { sleep 0.1 until worker }
    end

    def worker = processes.find { it[:command].start_with?("solid-queue-worker") }

    def processes
      `ps -A -o pid=,pgid=,rss=,command=`.lines.filter_map do |line|
        pid, group, kilobytes, command = line.split(" ", 4)
        { pid: pid.to_i, kilobytes: kilobytes.to_i, command: } if group.to_i == @process
      end
    end

    def rails = rails_with_credentials_in(@directory)

    def environment
      @key ||= encrypt(CREDENTIALS, "#{@directory}/credentials.yml.enc")

      {
        **super, "RAILS_ENV" => "production", "BASE_URL" => url, "RAILS_MASTER_KEY" => @key, "CACHE_DATABASE_URL" => url_of("#{@name}_cache"),
        "SOLID_QUEUE_IN_PUMA" => "true", "RAILS_MAX_THREADS" => nil, "WEB_CONCURRENCY" => nil, "JOB_CONCURRENCY" => nil,
        "PGGSSENCMODE" => "disable" # as config/database.yml has it outside of production
      }
    end

    def databases = [ *super, "#{@name}_cache" ]

    def url_of(database) = @database_server.dup.tap { it.path = "/#{database}" }.to_s
end
