// SPDX-License-Identifier: MPL-2.0

package main

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"os"
	"strconv"
	"strings"

	awsconfig "github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/ec2"
	"github.com/keepsmith/packer-templates/internal/ami"
)

func cleanup(ctx context.Context) error {
	logger := slog.New(slog.NewTextHandler(os.Stdout, nil))

	template := os.Getenv("TEMPLATE")
	environment := os.Getenv("ENVIRONMENT")

	keep, err := strconv.Atoi(cmp.Or(os.Getenv("KEEP"), "1"))
	if err != nil {
		return fmt.Errorf("parse keep: %w", err)
	}

	var apply bool
	if value := os.Getenv("APPLY"); value != "" {
		var err error
		apply, err = strconv.ParseBool(value)
		if err != nil {
			return fmt.Errorf("parse apply: %w", err)
		}
	}

	regionsInput := os.Getenv(strings.ToUpper(environment) + "_AMI_REGIONS")
	var regions []string
	if err := json.Unmarshal([]byte(regionsInput), &regions); err != nil {
		return fmt.Errorf("unmarshal regions: %w", err)
	}

	awsCfg, err := awsconfig.LoadDefaultConfig(ctx)
	if err != nil {
		return fmt.Errorf("load AWS config: %w", err)
	}

	cleaner, err := ami.NewCleaner(ami.NewCleanerParams{
		Template:    template,
		Environment: environment,
		Keep:        keep,
		Regions:     regions,
		Apply:       apply,
	}, ec2.NewFromConfig(awsCfg), logger)
	if err != nil {
		return fmt.Errorf("build cleaner: %w", err)
	}

	if err := cleaner.Clean(ctx); err != nil {
		return fmt.Errorf("clean: %w", err)
	}

	return nil
}
