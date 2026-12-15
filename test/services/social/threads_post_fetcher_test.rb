# frozen_string_literal: true

require "test_helper"

class Social::ThreadsPostFetcherTest < ActiveSupport::TestCase
  SOURCE = "https://www.threads.com/@player_one/post/DDzbnVKx57R"

  test "returns not_configured when THREADS_ACCESS_TOKEN is missing" do
    with_env("THREADS_ACCESS_TOKEN" => nil) do
      result = Social::ThreadsPostFetcher.call(SOURCE)
      assert_not result.fetched?
      assert_not result.quotable?
      assert_equal :not_configured, result.error
      assert_equal SOURCE, result.source_url
    end
  end

  test "fetches matching post id and text across paginated profile_posts responses" do
    page1_body = {
      data: [
        { id: "111", text: "Other post", permalink: "https://www.threads.net/@player_one/post/OTHER1" }
      ],
      paging: { cursors: { after: "cursor_2" } }
    }.to_json
    page2_body = {
      data: [
        { id: "987654321", text: "Looking for a tennis partner in Yekaterinburg", permalink: "https://www.threads.net/@player_one/post/DDzbnVKx57R" }
      ]
    }.to_json

    requested_uris = []
    responses = [ ok_response(page1_body), ok_response(page2_body) ]

    with_env("THREADS_ACCESS_TOKEN" => "test-token") do
      fetcher = Social::ThreadsPostFetcher.new(SOURCE)
      fetcher.define_singleton_method(:http_get) do |uri, method: :get|
        requested_uris << [ method, uri.to_s ]
        responses.shift
      end

      result = fetcher.call
      assert_nil result.error
      assert result.fetched?
      assert result.quotable?
      assert_equal "987654321", result.id
      assert_equal "Looking for a tennis partner in Yekaterinburg", result.text
      assert_equal SOURCE, result.source_url
      assert_nil result.error
      assert_equal 2, requested_uris.size
      assert_includes requested_uris.first.last, "username=player_one"
      assert_includes requested_uris.last.last, "after=cursor_2"
    end
  end

  test "returns api_unavailable when Meta API returns non-2xx" do
    with_env("THREADS_ACCESS_TOKEN" => "test-token") do
      fetcher = Social::ThreadsPostFetcher.new(SOURCE)
      fetcher.define_singleton_method(:http_get) do |_uri, method: :get|
        error_response("403", '{"error":{"message":"Missing threads_profile_discovery"}}')
      end

      result = fetcher.call
      assert_not result.fetched?
      assert_not result.quotable?
      assert_equal :api_unavailable, result.error
    end
  end

  test "resolves share link redirect before querying profile_posts" do
    share_url = "https://www.threads.com/share/D9fjScpyC"
    redirect = Net::HTTPFound.new("1.1", "302", "Found")
    redirect["location"] = SOURCE
    api_body = {
      data: [
        { id: "555777", text: "Court slot available in Belgrade", permalink: SOURCE }
      ]
    }.to_json

    api_response = ok_response(api_body)

    with_env("THREADS_ACCESS_TOKEN" => "test-token") do
      fetcher = Social::ThreadsPostFetcher.new(share_url)
      fetcher.define_singleton_method(:http_get) do |_uri, method: :get|
        method == :head ? redirect : api_response
      end

      result = fetcher.call
      assert_nil result.error
      assert result.fetched?
      assert_equal "555777", result.id
      assert_equal SOURCE, result.source_url
    end
  end

  private

  def ok_response(body)
    res = Net::HTTPOK.new("1.1", "200", "OK")
    res.define_singleton_method(:body) { body }
    res
  end

  def error_response(code, body)
    res = Net::HTTPForbidden.new("1.1", code, "Forbidden")
    res.define_singleton_method(:body) { body }
    res
  end

  def with_env(vars)
    old = vars.keys.index_with { |k| ENV[k] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    old.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
