RSpec.describe PostImporter do
  include ActiveJob::TestHelper

  describe "import" do
    let(:url) { 'http://wild-pegasus-appeared.dreamwidth.org/403.html?style=site&view=flat' }

    before(:each) { clear_enqueued_jobs }

    context "when validating url" do
      it "raises error on nil url" do
        importer = PostImporter.new(nil)
        expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "raises error on empty url" do
        importer = PostImporter.new('')
        expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "raises error without dreamwidth url" do
        importer = PostImporter.new('http://www.google.com')
        expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "raises error without dreamwidth.org url" do
        importer = PostImporter.new('http://www.dreamwidth.com')
        expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "raises error when the host merely ends with dreamwidth.org" do
        ['http://evildreamwidth.org/1.html', 'https://dreamwidth.org.evil.com/1.html', 'ftp://x.dreamwidth.org/1.html'].each do |bad_url|
          importer = PostImporter.new(bad_url)
          expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        end
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "accepts dreamwidth.org and its subdomains" do
        expect(PostImporter.valid_dreamwidth_url?('https://dreamwidth.org/foo')).to eq(true)
        expect(PostImporter.valid_dreamwidth_url?('http://wild-pegasus-appeared.dreamwidth.org/403.html')).to eq(true)
      end

      it "raises error on malformed url" do
        importer = PostImporter.new('http://localhostdreamwidth:3000index')
        expect { importer.import({}, user: nil) }.to raise_error(InvalidDreamwidthURL)
        expect(ScrapePostJob).not_to have_been_enqueued
      end
    end

    context "when validating duplicate imports" do
      let(:post) { create(:post, subject: 'linear b') }

      before(:each) do
        stub_fixture(url, 'scrape_no_replies')
        create(:character, screenname: 'wild_pegasus_appeared', user: post.user)
      end

      it "does not raise error on threaded imports" do
        importer = PostImporter.new(url)
        params = { board_id: post.board_id, threaded: true }
        expect { importer.import(params, user: nil) }.not_to raise_error
        expect(ScrapePostJob).to have_been_enqueued
      end

      it "raises error when the title is already in another continuity (#617)" do
        importer = PostImporter.new(url)
        params = { board_id: create(:board).id }
        expect { importer.import(params, user: nil) }.to raise_error(AlreadyImported, /another continuity/)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "imports into another continuity when told to import anyway" do
        importer = PostImporter.new(url)
        board = create(:board)
        params = ActionController::Parameters.new(board_id: board.id, import_anyway: '1').permit!
        expect { importer.import(params, user: nil) }.not_to raise_error
        expect(ScrapePostJob).to have_been_enqueued
        expect(ActiveJob::Base.queue_adapter.enqueued_jobs.last[:args].to_s).not_to include('import_anyway')
      end

      it "still refuses the same continuity when told to import anyway" do
        importer = PostImporter.new(url)
        params = { board_id: post.board_id, import_anyway: '1' }
        expect { importer.import(params, user: nil) }.to raise_error(AlreadyImported, /already been imported!/)
      end

      it "raises error on duplicate" do
        importer = PostImporter.new(url)
        params = { board_id: post.board_id }
        expect { importer.import(params, user: nil) }.to raise_error(AlreadyImported)
        expect(ScrapePostJob).not_to have_been_enqueued
      end
    end

    context "when validating duplicate usernames" do
      it "requires usernames to exist" do
        stub_fixture(url, 'scrape_no_replies')
        importer = PostImporter.new(url)
        expect { importer.import({}, user: nil) }.to raise_error(MissingUsernames)
        expect(ScrapePostJob).not_to have_been_enqueued
      end

      it "handles usernames with - instead of _" do
        create(:character, screenname: 'wild-pegasus-appeared')
        stub_fixture(url, 'scrape_no_replies')
        importer = PostImporter.new(url)
        expect { importer.import({}, user: nil) }.not_to raise_error
        expect(ScrapePostJob).to have_been_enqueued
      end
    end

    it "should enqueue a job on success" do
      create(:character, screenname: 'wild_pegasus_appeared')
      stub_fixture(url, 'scrape_no_replies')
      importer = PostImporter.new(url)
      params = { board_id: 5, section_id: 3, status: 1, threaded: true }
      user = User.find_by(id: 2)
      expect { importer.import(params, user: user) }.not_to raise_error
      expect(ScrapePostJob).to have_been_enqueued.with(url, params, user: user).on_queue('low')
    end
  end
end
