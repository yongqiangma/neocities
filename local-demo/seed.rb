# frozen_string_literal: true
# Run inside the web container. Only creates a local development account.
require 'bundler/setup'
require './environment'

abort 'Demo seeding is only allowed in development' unless ENV['RACK_ENV'] == 'development'
abort 'Refusing to seed a non-local database' unless $config['database'] == 'postgres://neocities:neocities-local-only@db/neocities'

username = 'localdemo'
if Site[username: username]
  puts "Local demo account already exists: #{username}"
  exit
end

Site.create(
  username: username,
  password: 'LocalDemo2026!',
  email: 'localdemo@example.com',
  email_confirmed: true,
  phone_verified: true,
  tutorial_required: false,
  send_emails: false,
  created_at: Time.now,
  updated_at: Time.now,
  site_updated_at: Time.now
)

puts "Created local demo account: #{username}"
