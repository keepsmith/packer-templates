// SPDX-License-Identifier: MPL-2.0

package ami_test

import (
	"context"
	"log/slog"
	"testing"

	"github.com/aws/aws-sdk-go-v2/service/ec2"
	"github.com/aws/aws-sdk-go-v2/service/ec2/types"
	"github.com/keepsmith/packer-templates/internal/ami"
	"github.com/keepsmith/packer-templates/internal/generated/mocks"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/mock"
	"github.com/stretchr/testify/require"
)

func TestCleaner(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(t.Output(), nil))

	ec2Client := mocks.NewEC2Client(t)
	ec2Client.EXPECT().DescribeImages(mock.Anything, mock.Anything, mock.Anything).
		RunAndReturn(func(_ context.Context, input *ec2.DescribeImagesInput, opts ...func(*ec2.Options)) (*ec2.DescribeImagesOutput, error) {
			require.Equal(t, []string{"self"}, input.Owners)
			require.Len(t, opts, 1)

			var options ec2.Options
			opts[0](&options)
			require.Equal(t, "eu-central-1", options.Region)

			return &ec2.DescribeImagesOutput{
				Images: []types.Image{
					{ // valid candidate, will be deregistered
						ImageId:      new("ami-1"),
						Name:         new("keepsmith-openbao-2.7.0-staging-20261001T123013Z.abcd123-linux-amd64"),
						CreationDate: new("2026-10-01T12:30:13.000Z"),
						State:        types.ImageStateAvailable,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("openbao")},
							{Key: new("environment"), Value: new("staging")},
						},
					},
					{ // valid candidate
						ImageId:      new("ami-2"),
						Name:         new("keepsmith-openbao-2.7.0-staging-20261002T123013Z.abcd123-linux-amd64"),
						CreationDate: new("2026-10-02T12:30:13.000Z"),
						State:        types.ImageStateAvailable,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("openbao")},
							{Key: new("environment"), Value: new("staging")},
						},
					},
					{ // different product
						ImageId:      new("ami-3"),
						Name:         new("keepsmith-agent-staging-20261002T123013Z.abcd123-linux-amd64"),
						CreationDate: new("2026-10-02T12:30:13.000Z"),
						State:        types.ImageStateAvailable,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("agent")},
							{Key: new("environment"), Value: new("staging")},
						},
					},
					{ // different environment
						ImageId:      new("ami-4"),
						Name:         new("keepsmith-openbao-2.7.0-development-20261002T123013Z.abcd123-linux-amd64"),
						CreationDate: new("2026-10-02T12:30:13.000Z"),
						State:        types.ImageStateAvailable,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("openbao")},
							{Key: new("environment"), Value: new("development")},
						},
					},
					{ // image not available
						ImageId:      new("ami-5"),
						Name:         new("keepsmith-openbao-2.7.0-staging-20261001T123013Z.abcd123-linux-amd64"),
						CreationDate: new("2026-10-01T12:30:13.000Z"),
						State:        types.ImageStatePending,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("openbao")},
							{Key: new("environment"), Value: new("staging")},
						},
					},
					{ // different image name
						ImageId:      new("ami-6"),
						Name:         new("foo-bar-123"),
						CreationDate: new("2026-10-02T12:30:13.000Z"),
						State:        types.ImageStateAvailable,
						Tags: []types.Tag{
							{Key: new("product"), Value: new("openbao")},
							{Key: new("environment"), Value: new("staging")},
						},
					},
				},
			}, nil
		}).Once()
	ec2Client.EXPECT().DescribeImages(mock.Anything, mock.Anything, mock.Anything).
		RunAndReturn(func(_ context.Context, input *ec2.DescribeImagesInput, opts ...func(*ec2.Options)) (*ec2.DescribeImagesOutput, error) {
			assert.Equal(t, []string{"self"}, input.Owners)
			require.Len(t, opts, 1)

			var options ec2.Options
			opts[0](&options)
			assert.Equal(t, "eu-west-1", options.Region)

			return &ec2.DescribeImagesOutput{}, nil
		}).Once()

	ec2Client.EXPECT().DeregisterImage(mock.Anything, mock.Anything, mock.Anything).
		RunAndReturn(func(_ context.Context, input *ec2.DeregisterImageInput, opts ...func(*ec2.Options)) (*ec2.DeregisterImageOutput, error) {
			assert.Equal(t, "ami-1", *input.ImageId)
			assert.Equal(t, true, *input.DeleteAssociatedSnapshots)

			var options ec2.Options
			opts[0](&options)
			assert.Equal(t, "eu-central-1", options.Region)

			return &ec2.DeregisterImageOutput{
				Return: new(true),
				DeleteSnapshotResults: []types.DeleteSnapshotReturnCode{
					{
						SnapshotId: new("snapshot-123"),
						ReturnCode: types.SnapshotReturnCodesSuccess,
					},
				},
			}, nil
		})

	cleaner, err := ami.NewCleaner(ami.NewCleanerParams{
		Template:    "openbao",
		Environment: "staging",
		Keep:        1,
		Regions:     []string{"eu-central-1", "eu-west-1"},
		Apply:       true,
	}, ec2Client, logger)
	require.NoError(t, err)

	require.NoError(t, cleaner.Clean(t.Context()))
}
