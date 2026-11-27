// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/keepsmith/packer-templates/internal/ami"
)

func build(ctx context.Context) error {
	shaOutput, err := output(ctx, "git", "rev-parse", "--short=8", "HEAD")
	if err != nil {
		return err
	}
	sha := strings.TrimSpace(string(shaOutput))

	timestamp := time.Now().UTC()
	environment := os.Getenv("ENVIRONMENT")

	var builder *ami.Builder
	if environment == "production" {
		builder, err = ami.NewProductionBuilder(os.Getenv("RELEASE_TAG"), sha, timestamp)
	} else {
		template := os.Getenv("TEMPLATE")
		switch template {
		case "openbao":
			builder, err = ami.NewNonProductionOpenBaoBuilder(environment, os.Getenv("SOFTWARE_VERSION"), sha, timestamp)
		case "agent":
			builder, err = ami.NewNonProductionAgentBuilder(environment, sha, timestamp)
		default:
			return fmt.Errorf("invalid template %q", os.Getenv("TEMPLATE"))
		}
	}
	if err != nil {
		return fmt.Errorf("new builder: %w", err)
	}

	variables := builder.Variables()
	dir := templateDir(builder.Template())

	fmt.Println("Building", builder.AMIName())

	if err := runPacker(ctx, dir, variables, "init", "."); err != nil {
		return err
	}
	if err := runPacker(ctx, dir, variables, "validate", "."); err != nil {
		return err
	}
	if err := os.Remove(filepath.Join(dir, "manifest.json")); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}

	return runPacker(ctx, dir, variables, "build", ".")
}

func runPacker(ctx context.Context, dir string, variables map[string]string, args ...string) error {
	cmd := exec.CommandContext(ctx, "packer", args...)
	cmd.Dir = dir
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Env = os.Environ()
	for name, value := range variables {
		cmd.Env = append(cmd.Env, "PKR_VAR_"+name+"="+value)
	}

	if err := cmd.Run(); err != nil {
		return fmt.Errorf("run packer: %w", err)
	}

	return nil
}
