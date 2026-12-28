require "test_helpers/running_postie"
require "test_helpers/production_boot"

# A postie in production mode with its jobs in the web server, as README.md starts it, that can be killed and started again.
# It has the default threads and processes, whatever the shell of the tests sets.
class ProductionPostie < RunningPostie
  HISTORY = 90_000 # events, as a busy team has them after the 30 days that postie keeps them

  def initialize(**settings)
    @settings = settings
    super()
  end

  # Makes a source that sends each event as it is to this URL, as it did with many before. Gives the URL for its webhooks.
  def connect(url, most_per_second: nil)
    webhook_url = ask <<~RUBY
      project = Project.first
      source = Source.create!(project:, name: "To #{url}", kind: "generic")
      destination = Destination::Http.create!(
        project:, name: "#{url}", url: "#{url}", most_per_second: "#{most_per_second}"
      )
      Connection.create!(source:, destination:, transform: Transform.starter("http"))
      puts Rails.application.routes.url_helpers.hook_url(source.token)
    RUBY
    add_history_of_newest_connection
    webhook_url
  end

  # What a script of the console prints last.
  def ask(script)
    output, status = Open3.capture2e(environment, "bin/rails", "runner", script, chdir: Rails.root.to_s)
    status.success? ? output.lines.last.chomp : raise(output)
  end

  def kill
    Process.kill :KILL, -@process
    Process.wait @process
  end

  def start_again = start_server

  def restart
    stop_process
    start_server
  end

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

    def add_history_of_newest_connection
      in_database do |database|
        database.execute_batch(<<~SQL)
          BEGIN IMMEDIATE;
          INSERT INTO events (source_id, headers, body, sent_at, created_at, updated_at)
          WITH RECURSIVE past(age) AS (SELECT #{HISTORY} UNION ALL SELECT age - 1 FROM past WHERE age > 1)
          SELECT connections.source_id, '{}', json_object('note', printf('%.2000c', 'x')), time, time, time
          FROM (SELECT strftime('%Y-%m-%d %H:%M:%f000', 'now', printf('-%d seconds', age * 25)) AS time FROM past)
          JOIN connections ON connections.id = (SELECT max(id) FROM connections);

          INSERT INTO deliveries
            (event_id, connection_id, destination_id, status, next_attempt_at, give_up_at, delivered_at, created_at, updated_at)
          SELECT events.id, connections.id, connections.destination_id, 'delivered', time, time, time, time, time
          FROM (SELECT id, source_id, created_at AS time FROM events) AS events
          JOIN connections ON connections.source_id = events.source_id
          WHERE connections.id = (SELECT max(id) FROM connections)
          ORDER BY events.id;

          INSERT INTO attempts
            (delivery_id, destination_id, sent_at, duration, response_code, request_body, response_body, created_at, updated_at)
          SELECT id, destination_id, created_at, 50, 200, '{}', 'ok', created_at, created_at
          FROM deliveries WHERE connection_id = (SELECT max(id) FROM connections);
          COMMIT;
        SQL
      end
    end

    def worker = processes.find { it[:command].start_with?("solid-queue-worker") }

    def processes
      `ps -A -o pid=,pgid=,rss=,command=`.lines.filter_map do |line|
        pid, group, kilobytes, command = line.split(" ", 4)
        { pid: pid.to_i, kilobytes: kilobytes.to_i, command: } if group.to_i == @process
      end
    end

    def environment
      {
        **super,
        **ProductionBoot::REQUIRED,
        "RAILS_ENV" => "production",
        "BASE_URL" => url,
        "SOLID_QUEUE_IN_PUMA" => "true",
        "RAILS_MAX_THREADS" => nil,
        "WEB_CONCURRENCY" => nil,
        "JOB_CONCURRENCY" => nil,
        **@settings
      }
    end
end
