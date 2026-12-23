RSpec.describe Icon::HttpsUpgrade do
  let(:out) { StringIO.new }

  before(:each) { allow(Resolv).to receive(:getaddresses).and_return(['93.184.215.14']) }

  def upgrader(apply: true)
    Icon::HttpsUpgrade.new(apply: apply, out: out)
  end

  it "switches an icon whose https address serves an image" do
    icon = create(:icon, url: 'http://example.com/a.png')
    stub_request(:get, 'https://example.com/a.png').to_return(status: 200, headers: { 'Content-Type' => 'image/png' })

    upgrader.run
    expect(icon.reload.url).to eq('https://example.com/a.png')
    expect(out.string).to include('switched: 1')
  end

  it "only reports in a dry run" do
    icon = create(:icon, url: 'http://example.com/a.png')
    stub_request(:get, 'https://example.com/a.png').to_return(status: 200, headers: { 'Content-Type' => 'image/png' })

    upgrader(apply: false).run
    expect(icon.reload.url).to eq('http://example.com/a.png')
    expect(out.string).to include('would_switch: 1')
  end

  it "leaves icons whose https address is missing or isn't an image" do
    missing = create(:icon, url: 'http://example.com/gone.png')
    page = create(:icon, url: 'http://example.com/page.png')
    stub_request(:get, 'https://example.com/gone.png').to_return(status: 404)
    stub_request(:get, 'https://example.com/page.png').to_return(status: 200, headers: { 'Content-Type' => 'text/html' })

    results = upgrader.run
    expect(results.map(&:detail)).to contain_exactly('HTTP 404', 'not an image (text/html)')
    expect([missing.reload.url, page.reload.url]).to eq(['http://example.com/gone.png', 'http://example.com/page.png'])
  end

  it "follows redirects to an https image" do
    icon = create(:icon, url: 'http://example.com/old.png')
    stub_request(:get, 'https://example.com/old.png').to_return(status: 301, headers: { 'Location' => '/new.png' })
    stub_request(:get, 'https://example.com/new.png').to_return(status: 200, headers: { 'Content-Type' => 'image/png' })

    upgrader.run
    expect(icon.reload.url).to eq('https://example.com/old.png')
  end

  it "does not follow a redirect back to http" do
    icon = create(:icon, url: 'http://example.com/old.png')
    stub_request(:get, 'https://example.com/old.png').to_return(status: 302, headers: { 'Location' => 'http://example.com/old.png' })

    expect(upgrader.run.first.detail).to eq('redirects to http')
    expect(icon.reload.url).to eq('http://example.com/old.png')
  end

  it "stops trying a host after its https fails to connect" do
    create(:icon, url: 'http://nossl.example/a.png')
    create(:icon, url: 'http://nossl.example/b.png')
    stub_request(:get, /https:\/\/nossl\.example\//).to_raise(OpenSSL::SSL::SSLError)

    results = upgrader.run
    expect(results.map(&:outcome)).to eq([:failed, :skipped])
    expect(a_request(:get, /https:\/\/nossl\.example\//)).to have_been_made.once
  end

  it "refuses private addresses" do
    allow(Resolv).to receive(:getaddresses).and_return(['10.0.0.5'])
    create(:icon, url: 'http://internal.example/a.png')

    expect(upgrader.run.first.detail).to eq('private address')
    expect(a_request(:get, /internal\.example/)).not_to have_been_made
  end
end
