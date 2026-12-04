RSpec.describe Icon::Reuploader do
  describe 'validations' do
    it 'rejects malformed url'
    it 'rejects non-image'
    it 'rejects too large file'
  end

  pending 'works' do
    create(:icon, url: 'https://pbs.twimg.com/profile_images/482603626/avatar.png') # from seeds
    # scrapes image correctly
    # uploads image correct
    # updates icon correctly
  end

  it 'handles unusual file-types'

  it 'handles large icons'

  describe '.check_url!' do
    def resolving(host, *addresses)
      allow(Resolv).to receive(:getaddresses).with(host).and_return(addresses)
    end

    it 'accepts a public http(s) URL' do
      resolving('images.example.org', '93.184.215.14', '2606:2800:21f:cb07:6820:80da:af6b:8b2c')
      expect(Icon::Reuploader.check_url!('https://images.example.org/icon.png').host).to eq('images.example.org')
    end

    it 'refuses other schemes' do
      ['ftp://images.example.org/icon.png', 'file:///etc/passwd', 'gopher://images.example.org/'].each do |url|
        expect { Icon::Reuploader.check_url!(url) }.to raise_error(Icon::Reuploader::UnsafeUrlError)
      end
    end

    it 'refuses hosts that resolve to internal addresses' do
      {
        'loopback.test' => '127.0.0.1', 'private.test' => '10.1.2.3', 'lan.test' => '192.168.0.10',
        'metadata.test' => '169.254.169.254', 'zero.test' => '0.0.0.0', 'v6loop.test' => '::1',
        'v6local.test' => 'fd00::1', 'mapped.test' => '::ffff:127.0.0.1',
      }.each do |host, address|
        resolving(host, address)
        expect { Icon::Reuploader.check_url!("http://#{host}/icon.png") }.to raise_error(Icon::Reuploader::UnsafeUrlError), host
      end
    end

    it 'refuses a host with any internal address among public ones' do
      resolving('mixed.test', '93.184.215.14', '127.0.0.1')
      expect { Icon::Reuploader.check_url!('https://mixed.test/icon.png') }.to raise_error(Icon::Reuploader::UnsafeUrlError)
    end

    it 'refuses unresolvable hosts and malformed URLs' do
      resolving('nowhere.test')
      expect { Icon::Reuploader.check_url!('https://nowhere.test/icon.png') }.to raise_error(Icon::Reuploader::UnsafeUrlError)
      expect { Icon::Reuploader.check_url!('http://exa mple.com/') }.to raise_error(Icon::Reuploader::UnsafeUrlError)
    end
  end
end
