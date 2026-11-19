# frozen_string_literal: true

# Use this file to easily define all of your cron jobs.
#
# It's helpful, but not entirely necessary to understand cron before proceeding.
# http://en.wikipedia.org/wiki/Cron

# Example:
#
# set :output, "/path/to/my/cron_log.log"
#
# every 2.hours do
#   command "/usr/bin/some_great_command"
#   runner "MyModel.some_method"
#   rake "some:great:rake:task"
# end
#
# every 4.days do
#   runner "AnotherModel.prune_old_records"
# end

# Learn more: http://github.com/javan/whenever

# Improve this:
# - It is creating cron jobs that include the environment, which isn't working
# - It's just not working; I'm not sure why. The tasks work and cron starts them, but nothing happens.

set :output, Rails.root.join('log/cron.log')

# find new XRAY.fm broadcasts (and backfill gaps) by ID, then scrape what was found
every 4.hours do
  rake 'scrape:find_missing_xray_broadcasts scrape:missing_xray_broadcasts LIMIT=50 THROTTLE_SECS=2'
end

# pick up new shows from the broadcasts index
every :sunday, at: '3:00 am' do
  rake 'scrape:broadcast_titles STATION_ID=1'
end

# rubocop:disable Metrics/LineLength
# crontab with logging (the real crontab also needs this PATH line at the top)
# PATH=/Users/christopherneal/.asdf/shims:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin
# 0 */4 * * * /bin/bash -l -c 'cd /Users/christopherneal/dev/ode_to_a_mixtape_api && echo "scrape xray broadcasts by id cron job started at $(date)" >> /Users/christopherneal/cron_log.txt && bundle exec rake scrape:find_missing_xray_broadcasts scrape:missing_xray_broadcasts LIMIT=50 THROTTLE_SECS=2 --silent && echo "scrape xray broadcasts by id cron job completed at $(date)" >> /Users/christopherneal/cron_log.txt'
# 0 3 * * 0 /bin/bash -l -c 'cd /Users/christopherneal/dev/ode_to_a_mixtape_api && echo "scrape broadcast titles cron job started at $(date)" >> /Users/christopherneal/cron_log.txt && bundle exec rake scrape:broadcast_titles STATION_ID=1 --silent && echo "scrape broadcast titles cron job completed at $(date)" >> /Users/christopherneal/cron_log.txt'
# rubocop:enable Metrics/LineLength
