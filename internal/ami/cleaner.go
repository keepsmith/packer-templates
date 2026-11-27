// SPDX-License-Identifier: MPL-2.0

package ami

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"slices"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/ec2"
	"github.com/aws/aws-sdk-go-v2/service/ec2/types"
)

// Cleaner cleans up old AMI images and snapshots.
type Cleaner struct {
	template    string
	environment string
	keep        int
	regions     []string
	apply       bool
	ec2Client   EC2Client
	logger      *slog.Logger
}

// EC2Client is an EC2 client.
type EC2Client interface {
	DescribeImages(ctx context.Context, params *ec2.DescribeImagesInput, optFns ...func(*ec2.Options)) (*ec2.DescribeImagesOutput, error)
	DeregisterImage(ctx context.Context, params *ec2.DeregisterImageInput, optFns ...func(*ec2.Options)) (*ec2.DeregisterImageOutput, error)
}

// NewCleanerParams are the params for creating a new Cleaner.
type NewCleanerParams struct {
	Template    string
	Environment string
	Keep        int
	Regions     []string
	Apply       bool
}

// NewCleaner creates a new Cleaner.
func NewCleaner(params NewCleanerParams, ec2Client EC2Client, logger *slog.Logger) (*Cleaner, error) {
	if params.Template != "openbao" && params.Template != "agent" {
		return nil, fmt.Errorf("invalid template: %q", params.Template)
	}

	if params.Environment == "production" {
		return nil, errors.New("invalid production cleaner")
	}

	if params.Keep < 1 {
		return nil, fmt.Errorf("invalid number of images to keep: %d", params.Keep)
	}

	if len(params.Regions) < 1 {
		return nil, errors.New("no regions provided")
	}

	return &Cleaner{
		template:    params.Template,
		environment: params.Environment,
		keep:        params.Keep,
		regions:     params.Regions,
		apply:       params.Apply,
		ec2Client:   ec2Client,
		logger:      logger,
	}, nil
}

// Clean cleans up old AMIs and snapshots based on the configured Cleaner.
func (c *Cleaner) Clean(ctx context.Context) error {
	for _, region := range c.regions {
		if err := c.cleanupRegion(ctx, region); err != nil {
			return fmt.Errorf("cleanup region %s: %w", region, err)
		}
	}

	return nil
}

type candidateImage struct {
	ImageID      string
	Name         string
	CreationDate time.Time
}

func (c *Cleaner) cleanupRegion(ctx context.Context, region string) error {
	var images []types.Image
	var nextToken *string

	for {
		describeImagesOutput, err := c.ec2Client.DescribeImages(ctx, &ec2.DescribeImagesInput{
			Owners:    []string{"self"},
			NextToken: nextToken,
		}, func(options *ec2.Options) { options.Region = region })
		if err != nil {
			return fmt.Errorf("describe images: %w", err)
		}

		images = append(images, describeImagesOutput.Images...)

		if describeImagesOutput.NextToken == nil {
			break
		}

		nextToken = describeImagesOutput.NextToken
	}

	var candidates []candidateImage
	for _, img := range images {
		if !c.imageMatches(img) {
			continue
		}

		creationDate, err := time.Parse(time.RFC3339, aws.ToString(img.CreationDate))
		if err != nil {
			return fmt.Errorf("parse creation date: %w", err)
		}

		if aws.ToString(img.ImageId) == "" || creationDate.IsZero() {
			return fmt.Errorf("image missing ImageId or CreationDate")
		}

		candidates = append(candidates, candidateImage{
			ImageID:      aws.ToString(img.ImageId),
			Name:         aws.ToString(img.Name),
			CreationDate: creationDate,
		})
	}

	slices.SortFunc(candidates, func(a, b candidateImage) int {
		if result := b.CreationDate.Compare(a.CreationDate); result != 0 {
			return result
		}

		return strings.Compare(a.ImageID, b.ImageID)
	})

	for i, candidate := range candidates {
		logger := c.logger.With("image_id", candidate.ImageID, "name", candidate.Name, "created_at", candidate.CreationDate, "region", region)

		if i < c.keep {
			logger.Info("Keep image")
			continue
		}

		if !c.apply {
			logger.Info("Would deregister image")
			continue
		}

		logger.Info("Deregistering image")

		deregisterImageOutput, err := c.ec2Client.DeregisterImage(ctx, &ec2.DeregisterImageInput{
			ImageId:                   new(candidate.ImageID),
			DeleteAssociatedSnapshots: new(true),
		}, func(options *ec2.Options) { options.Region = region })
		if err != nil {
			return fmt.Errorf("deregister image: %w", err)
		}

		if ok := aws.ToBool(deregisterImageOutput.Return); !ok {
			return errors.New("deregister image failed")
		}

		var failed int
		for _, result := range deregisterImageOutput.DeleteSnapshotResults {
			switch result.ReturnCode {
			case types.SnapshotReturnCodesSuccess:
				c.logger.Info("Snapshot deleted", "snapshot_id", aws.ToString(result.SnapshotId))
			case types.SnapshotReturnCodesWarnSkipped:
				c.logger.Warn("Snapshot skipped", "snapshot_id", aws.ToString(result.SnapshotId))
			default:
				c.logger.Error("Error deleting snapshot", "snapshot_id", aws.ToString(result.SnapshotId), "return_code", result.ReturnCode)
				failed++
			}
		}

		if failed > 0 {
			return errors.New("failed to delete all snapshots")
		}

		logger.Info("Deregistered image")
	}

	return nil
}

func (c *Cleaner) imageMatches(img types.Image) bool {
	getTag := func(k string) string {
		for _, tag := range img.Tags {
			if aws.ToString(tag.Key) == k {
				return aws.ToString(tag.Value)
			}
		}

		return ""
	}

	if img.State != types.ImageStateAvailable {
		return false
	}

	if !strings.HasPrefix(aws.ToString(img.Name), "keepsmith-"+c.template) {
		return false
	}

	if getTag("product") != c.template {
		return false
	}

	if getTag("environment") != c.environment {
		return false
	}

	return true
}
