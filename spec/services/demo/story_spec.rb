require "rails_helper"

# The demo's pipeline and writing (5b): every claim cites a line the made-up resume holds, or, flagged, one of the
# background's or the links', so the record the seed writes keeps to the app's writing rules.
RSpec.describe Demo::Story do
  let(:resume) { Resume.lines_of(Demo::World::RESUME).map(&:downcase) }
  let(:elsewhere) do
    (Demo::World::BACKGROUND.values + Demo::World::LINKS.pluck(:text)).flat_map { |text| Resume.lines_of(text) }.map(&:downcase)
  end

  def cited(items) = items.values.flat_map { |from| Array(from[:resume]) }
  def flagged(items) = items.values.filter_map { |from| from[:background] }

  it "cites only lines the resume holds, and from the background or links only lines they hold" do
    on_resume = described_class::FABRIKAM_LETTER_LINES.map(&:first) + described_class::LITWARE_NOTE[:lines].map(&:first) +
                described_class::DRAFTED.values.flat_map { |written| written[:drew_on].map(&:first) } +
                described_class::TAILORED.values.flat_map { |tailored| cited(tailored[:changes]) } +
                described_class::REVIEWS.values.flat_map { |review| cited(review[:strengths]) + cited(review[:suggestions]) }
    off_resume = described_class::TAILORED.values.flat_map { |tailored| flagged(tailored[:changes]) } +
                 described_class::REVIEWS.values.flat_map { |review| flagged(review[:strengths]) + flagged(review[:suggestions]) }

    on_resume.uniq.each { |words| expect(resume).to include(a_string_including(words.downcase)), "no resume line holds #{words.inspect}" }
    off_resume.uniq.each do |words|
      expect(elsewhere).to include(a_string_including(words.downcase)), "no background or links line holds #{words.inspect}"
      expect(resume).not_to include(a_string_including(words.downcase)), "#{words.inspect} is on the resume: it isn't flagged"
    end
  end

  it "writes for roles the World has, at companies it has, and names their own people" do
    (described_class::REVIEWS.keys + described_class::DRAFTED.keys).each do |key, title|
      expect(Demo::World.role(Demo::World.company(key), title)).to be_present, "#{key}: no #{title}"
    end
    expect(described_class::CONTACTS.keys).to all(satisfy { |key| Demo::World.company(key) })
    described_class::CONTACTS.each do |key, people|
      people.filter_map { |person| person[:email] }.each { |email| expect(email).to end_with("@#{Demo::World.company(key)[:domain]}") }
    end
    expect(described_class.drafted("Acme", "Senior Solutions Engineer, Latin America", "cover_letter")).to be_present
    expect(described_class.reviewed("Nobody", "Anything")).to be_nil
  end
end
