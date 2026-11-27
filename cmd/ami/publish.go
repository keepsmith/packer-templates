// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
)

type packerManifest struct {
	Builds []struct {
		ArtifactID string            `json:"artifact_id"`
		Metadata   map[string]string `json:"custom_data"`
	} `json:"builds"`
}

func publish(ctx context.Context) error {
	tag := os.Getenv("RELEASE_TAG")
	if tag == "" {
		return errors.New("RELEASE_TAG is required")
	}

	template, _, _ := strings.Cut(tag, "-")
	manifestPath := filepath.Join(templateDir(template), "manifest.json")
	fptr, err := os.ReadFile(manifestPath)
	if err != nil {
		return fmt.Errorf("read manifest file: %w", err)
	}

	var manifest packerManifest
	if err := json.Unmarshal(fptr, &manifest); err != nil {
		return fmt.Errorf("unmarshal: %w", err)
	}

	if len(manifest.Builds) != 1 {
		return errors.New("publication requires a manifest containing one build")
	}

	build := manifest.Builds[0]
	metadata := build.Metadata
	if build.ArtifactID == "" {
		return errors.New("manifest contains no regional AMI IDs")
	}

	var notes strings.Builder
	fmt.Fprintln(&notes, "AMI:", metadata["ami_name"])
	fmt.Fprintln(&notes, "\nBuild metadata:")

	var keys []string
	for key := range metadata {
		keys = append(keys, key)
	}
	slices.Sort(keys)
	for _, key := range keys {
		fmt.Fprintf(&notes, "  %s: %s\n", key, metadata[key])
	}

	fmt.Fprintln(&notes, "\nRegions:")
	pairs := strings.Split(build.ArtifactID, ",")
	slices.Sort(pairs)
	for _, pair := range pairs {
		region, ami, ok := strings.Cut(pair, ":")
		if !ok || region == "" || ami == "" {
			return fmt.Errorf("invalid regional artifact %q", pair)
		}
		fmt.Fprintf(&notes, "  %s: %s\n", region, ami)
	}

	notesFile, err := os.CreateTemp("", "ami-release-*.md")
	if err != nil {
		return fmt.Errorf("create temp: %w", err)
	}
	defer os.Remove(notesFile.Name()) //nolint:errcheck

	if _, err := notesFile.WriteString(notes.String()); err != nil {
		notesFile.Close() //nolint:errcheck
		return fmt.Errorf("write string: %w", err)
	}
	if err := notesFile.Close(); err != nil {
		return fmt.Errorf("close file: %w", err)
	}

	return command(ctx, "", "gh", "release", "create", tag, "--verify-tag", "--title", tag, "--latest=false", "--notes-file", notesFile.Name(), manifestPath)
}
