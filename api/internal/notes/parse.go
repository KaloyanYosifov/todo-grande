// Package notes reads links, tags and task lines from the markdown of a note.
package notes

import (
	"regexp"
	"slices"
	"strings"
)

// Parsed holds what a note body refers to. Each list keeps the order of the
// first occurrence and has no duplicates.
type Parsed struct {
	Links   []string
	Tags    []string
	TaskIDs []string
}

var (
	linkRe   = regexp.MustCompile(`\[\[([^\]\n]+)\]\]`)
	tagRe    = regexp.MustCompile(`(^|\s)#([\p{L}\p{N}_-]+)`)
	taskRe   = regexp.MustCompile(`^\s*- \[( |x)\] .* \^t-([0-9a-f-]{36})\s*$`)
	inlineRe = regexp.MustCompile("`[^`\n]*`")
)

// Parse scans body line by line. It skips fenced code blocks and inline code
// spans.
func Parse(body string) Parsed {
	var p Parsed
	inFence := false
	for line := range strings.SplitSeq(body, "\n") {
		trimmed := strings.TrimSpace(line)
		if strings.HasPrefix(trimmed, "```") || strings.HasPrefix(trimmed, "~~~") {
			inFence = !inFence
			continue
		}
		if inFence {
			continue
		}
		if m := taskRe.FindStringSubmatch(line); m != nil {
			p.TaskIDs = appendNew(p.TaskIDs, m[2])
		}
		text := inlineRe.ReplaceAllString(line, " ")
		for _, m := range linkRe.FindAllStringSubmatch(text, -1) {
			if title := strings.TrimSpace(m[1]); title != "" {
				p.Links = appendNew(p.Links, title)
			}
		}
		for _, m := range tagRe.FindAllStringSubmatch(text, -1) {
			p.Tags = appendNew(p.Tags, m[2])
		}
	}
	return p
}

func appendNew(list []string, v string) []string {
	if slices.Contains(list, v) {
		return list
	}
	return append(list, v)
}
