RSpec.describe TagWrangling::Coverage do
  it "weights progress by taggings rather than by tags" do
    canonical = create(:label, canonical: true)
    create(:label)
    unreviewed = create(:label)
    create_list(:post, 3, labels: [canonical])
    create(:post, labels: [unreviewed])

    coverage = TagWrangling::Coverage.new(type: 'Label')

    expect(coverage.total_taggings).to eq(4)
    expect(coverage.canonical_taggings).to eq(3)
    expect(coverage.percentage).to eq(75.0)
    expect(coverage.remaining_tags).to eq(2)
  end

  it "counts only the requested type" do
    create(:post, labels: [create(:label)], settings: [create(:setting, canonical: true)])

    expect(TagWrangling::Coverage.new(type: 'Setting').percentage).to eq(100.0)
    expect(TagWrangling::Coverage.new(type: 'Label').percentage).to eq(0.0)
    expect(TagWrangling::Coverage.new.total_taggings).to eq(2)
  end

  it "reports full coverage when there are no taggings" do
    expect(TagWrangling::Coverage.new(type: 'Label').percentage).to eq(100.0)
  end
end
