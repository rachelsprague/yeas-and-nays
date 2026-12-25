# Local pipeline: download -> parse -> dbt -> JSON. Run `make all`.
DBT = cd transform && DBT_PROFILES_DIR=. uv run dbt

.PHONY: all ingest stage model export cards bot-preview site site-search site-serve test pytest sitetest toctest pagetest jstest workertest datatest clean

all: ingest stage model export

ingest:          ## download raw XML/JSON into data/raw/
	uv run yan ingest

stage:           ## parse data/raw/ into Parquet under data/staged/
	uv run yan stage

model:           ## build and test dbt models (unit tests, models, data tests)
	$(DBT) build

export:          ## write JSON for the bot and site into data/out/
	uv run yan export

cards:           ## draw vote pages' link card images into site/assets/cards/
	uv run yan cards

bot-preview:     ## print the 10 most recent postable votes (dry run, never publishes)
	uv run yan bot preview -n 10

site: cards      ## build the Jekyll site from data/out/ into site/_site/
	cd site && bundle install --quiet && bundle exec jekyll build

site-search: cards  ## build the site and its Pagefind search index, then serve both (Pagefind prints the address)
	cd site && bundle install --quiet && { [ node_modules/.package-lock.json -nt package-lock.json ] || npm ci --ignore-scripts --no-audit --no-fund; } && bundle exec jekyll build && npx --no-install pagefind --site _site --serve

site-serve: cards  ## build and serve the site at http://localhost:4000
	cd site && bundle install --quiet && bundle exec jekyll serve

test: pytest sitetest toctest pagetest jstest workertest  ## Python, site plugin, built contents lists, built pages, site JS and Worker tests (dbt tests run as part of `make model`)

pytest:
	uv run pytest -q

sitetest:        ## tests for the site's Jekyll plugin
	cd site && bundle install --quiet && bundle exec ruby test/yan_data_test.rb

toctest:         ## build the site and check its contents lists (about 30 s)
	cd site && bundle install --quiet && bundle exec ruby test/toc_test.rb

pagetest:        ## build the site with test data files and check /corrections/, /whats-new/, /how/, /notes/, the home page's notes and /keep-up/ (about two minutes)
	cd site && bundle install --quiet && bundle exec ruby test/pages_test.rb

jstest:          ## tests for the site's JS (Node and jsdom, pinned in site/package-lock.json)
	cd site && npm ci --ignore-scripts --no-audit --no-fund && node --test "test/*.test.js"

workertest:      ## tests for the YouTube live-status Worker (workers/youtube-live; Node, no dependencies)
	cd workers/youtube-live && node --test "*.test.js"

datatest:        ## check the site's definitions, district map and /data/ field list against data/out/
	cd site && bundle install --quiet && bundle exec ruby test/data_test.rb

clean:           ## remove local intermediate files (keeps raw downloads)
	rm -rf data/staged data/warehouse.duckdb transform/target transform/logs site/_site site/.jekyll-cache site/assets/cards
