RSpec.describe TagWrangling::DuplicateClusters do
  describe ".normalize" do
    it "ignores case, punctuation and a plural ending" do
      names = ['Bar Fight', 'bar-fights', 'BAR FIGHT!', 'Bar Fightes']
      expect(names.map { |name| TagWrangling::DuplicateClusters.normalize(name) }.uniq).to eq(['bar fight'])
    end

    it "leaves short words alone" do
      expect(TagWrangling::DuplicateClusters.normalize('Bus')).to eq('bus')
    end
  end

  describe "#clusters" do
    it "groups tags of one type whose names normalize alike" do
      first = create(:label, name: 'Bar Fight')
      second = create(:label, name: 'bar fights')
      create(:label, name: 'Unrelated')
      create(:setting, name: 'Bar Fight')

      clusters = TagWrangling::DuplicateClusters.new.clusters

      expect(clusters.size).to eq(1)
      expect(clusters.first).to include(type: 'Label', normalized: 'bar fight')
      expect(clusters.first[:tag_ids]).to match_array([first.id, second.id])
    end

    it "leaves out synonyms and unwrangleable tags" do
      canonical = create(:label, name: 'Bar Fight', canonical: true)
      create(:label, name: 'bar fights', merger: canonical)
      create(:label, name: 'Bar-Fight', unwrangleable: true)

      expect(TagWrangling::DuplicateClusters.new(type: 'Label').clusters).to be_empty
    end
  end
end
