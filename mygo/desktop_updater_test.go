package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDesktopUpdaterGitHubReleaseCheck(t *testing.T) {
	var payload githubRelease
	statusCode := http.StatusOK
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(statusCode)
		if statusCode == http.StatusOK {
			_ = json.NewEncoder(w).Encode(payload)
		}
	}))
	defer ts.Close()

	u := &DesktopUpdater{
		releaseAPI: ts.URL,
		httpClient: ts.Client(),
		currentVer: "2.0.0",
	}

	// 1. Newer release available
	payload = githubRelease{
		TagName:     "v2.1.0",
		Body:        "- 新增团队协作支持",
		HTMLURL:     "https://github.com/Jimmy9815/Cadence/releases/tag/v2.1.0",
		PublishedAt: "2026-12-25T08:00:00Z",
	}
	res, err := u.Check(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if !res.Available || res.LatestVersion != "2.1.0" || res.DownloadURL == "" || !strings.Contains(res.ReleaseNotes, "团队协作") {
		t.Fatalf("expected newer release detected, got %+v", res)
	}

	// 2. Same or older version -> up to date
	payload.TagName = "v2.0.0"
	res, err = u.Check(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if res.Available || !strings.Contains(res.Message, "最新") {
		t.Fatalf("expected up-to-date result, got %+v", res)
	}

	// 3. No releases yet (404) -> clean up-to-date message without error
	statusCode = http.StatusNotFound
	res, err = u.Check(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if res.Available || !strings.Contains(res.Message, "尚无正式发布包") {
		t.Fatalf("expected clean 404 handling, got %+v", res)
	}
}
