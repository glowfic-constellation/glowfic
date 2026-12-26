RSpec.describe WrappedHelper do
  describe "#wrapped_wash" do
    it "paints three washes and some splatter through a watercolor filter" do
      wash = Nokogiri::HTML.fragment(helper.wrapped_wash(4))
      expect(wash.at('svg')['aria-hidden']).to eq('true')
      expect(wash.at('g')['filter']).to eq("url(#wrapped-watercolor-#{4 % WrappedHelper::WASH_FILTERS})")
      expect(wash.css('ellipse').size).to eq(3)
      expect(wash.css('circle').size).to be_between(3, 7)
    end

    it "is the same for the same seed and differs between seeds" do
      first = helper.wrapped_wash(2)
      expect(helper.wrapped_wash(2)).to eq(first)
      expect(helper.wrapped_wash(3)).not_to eq(first)
    end
  end
end
