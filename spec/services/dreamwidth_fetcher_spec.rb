RSpec.describe DreamwidthFetcher do
  let(:url) { 'https://wild-pegasus-appeared.dreamwidth.org/253.html' }

  it "returns the page" do
    stub_request(:get, url).to_return(status: 200, body: 'page')
    expect(DreamwidthFetcher.get(url)).to eq('page')
  end

  it "follows a redirect within Dreamwidth" do
    stub_request(:get, url).to_return(status: 301, headers: { 'Location' => '/253.html?style=site' })
    stub_request(:get, "#{url}?style=site").to_return(status: 200, body: 'moved page')
    expect(DreamwidthFetcher.get(url)).to eq('moved page')
  end

  it "refuses a redirect off Dreamwidth" do
    stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'http://169.254.169.254/latest/meta-data/' })
    inside = stub_request(:get, 'http://169.254.169.254/latest/meta-data/')
    expect { DreamwidthFetcher.get(url) }.to raise_error(InvalidDreamwidthURL)
    expect(inside).not_to have_been_requested
  end

  it "refuses a URL off Dreamwidth" do
    expect { DreamwidthFetcher.get('http://localhost:3000/') }.to raise_error(InvalidDreamwidthURL)
  end

  it "stops after a few redirects" do
    stub_request(:get, url).to_return(status: 302, headers: { 'Location' => url })
    expect { DreamwidthFetcher.get(url) }.to raise_error(InvalidDreamwidthURL, 'Too many redirects.')
    expect(a_request(:get, url)).to have_been_made.times(DreamwidthFetcher::MAX_REDIRECTS + 1)
  end
end
