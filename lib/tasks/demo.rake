# The demo (Stage 5b): a made-up job search to look at, in a database of its own (Demo, for its guards).
namespace :demo do
  desc "Seed the demo's made-up record (5b), only with PROVENANCE_PIPELINE_DEMO=1, into a database named for the demo, " \
       "new, empty or made by this seed: never anyone's record"
  task seed: :environment do
    puts Demo.seed!
  rescue Demo::Refused => e
    abort "Nothing was written: #{e.message}."
  end
end
