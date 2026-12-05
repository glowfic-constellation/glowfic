web: env STATEMENT_TIMEOUT=10s bundle exec puma -C config/puma.rb
worker: env TERM_CHILD=1 RESQUE_PRE_SHUTDOWN_TIMEOUT=20 RESQUE_TERM_TIMEOUT=7 QUEUES=mailer,notifier,high,* bundle exec rake resque:work
release: env LOCK_TIMEOUT=5s STATEMENT_TIMEOUT=0 bundle exec rails db:migrate
