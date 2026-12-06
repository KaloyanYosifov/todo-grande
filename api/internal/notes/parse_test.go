package notes

import (
	"slices"
	"testing"
)

func TestParse(t *testing.T) {
	const taskID = "8f2c1a3b-4d5e-4f60-8a71-92b3c4d5e6f7"
	cases := []struct {
		name  string
		body  string
		links []string
		tags  []string
		tasks []string
	}{
		{"links", "see [[Trip to Plovdiv]] and [[Gift list]]", []string{"Trip to Plovdiv", "Gift list"}, nil, nil},
		{"tags without duplicates", "#travel #travel and #home-2", nil, []string{"travel", "home-2"}, nil},
		{"heading is no tag", "# Heading", nil, nil, nil},
		{"inline code is no tag", "`#code`", nil, nil, nil},
		{"task line", "- [ ] Buy tickets ^t-" + taskID, nil, nil, []string{taskID}},
		{"empty link", "[[ ]]", nil, nil, nil},
		{"link in fenced code", "```\nsee [[Hidden]]\n```", nil, nil, nil},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := Parse(tc.body)
			if !slices.Equal(got.Links, tc.links) {
				t.Errorf("Links = %q, want %q", got.Links, tc.links)
			}
			if !slices.Equal(got.Tags, tc.tags) {
				t.Errorf("Tags = %q, want %q", got.Tags, tc.tags)
			}
			if !slices.Equal(got.TaskIDs, tc.tasks) {
				t.Errorf("TaskIDs = %q, want %q", got.TaskIDs, tc.tasks)
			}
		})
	}
}
