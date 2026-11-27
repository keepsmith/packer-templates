// SPDX-License-Identifier: MPL-2.0

package ami_test

import (
	"testing"
	"time"

	"github.com/keepsmith/packer-templates/internal/ami"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestBuilder(t *testing.T) {
	testCases := []struct {
		name     string
		builder  *ami.Builder
		wantName string
		wantVars map[string]string
	}{
		{
			name:     "production OpenBao AMI",
			builder:  productionBuilder(t, "openbao-2.7.1-r1", "abcd123"),
			wantName: "keepsmith-openbao-2.7.1-r1-linux-amd64",
			wantVars: map[string]string{
				"ami_name":         "keepsmith-openbao-2.7.1-r1-linux-amd64",
				"environment":      "production",
				"build_timestamp":  "20261001T123013Z",
				"git_sha":          "abcd123",
				"image_revision":   "1",
				"software_version": "2.7.1",
			},
		},
		{
			name:     "production agent AMI",
			builder:  productionBuilder(t, "agent-r21", "abcd123"),
			wantName: "keepsmith-agent-r21-linux-amd64",
			wantVars: map[string]string{
				"ami_name":        "keepsmith-agent-r21-linux-amd64",
				"environment":     "production",
				"build_timestamp": "20261001T123013Z",
				"git_sha":         "abcd123",
				"image_revision":  "21",
			},
		},
		{
			name:     "staging OpenBao AMI",
			builder:  nonProductionOpenBaoBuilder(t, "staging", "2.7.0", "abcd123"),
			wantName: "keepsmith-openbao-2.7.0-staging-20261001T123013Z.abcd123-linux-amd64",
			wantVars: map[string]string{
				"ami_name":         "keepsmith-openbao-2.7.0-staging-20261001T123013Z.abcd123-linux-amd64",
				"environment":      "staging",
				"build_timestamp":  "20261001T123013Z",
				"git_sha":          "abcd123",
				"software_version": "2.7.0",
			},
		},
		{
			name:     "staging agent AMI",
			builder:  nonProductionAgentBuilder(t, "staging", "abcd123"),
			wantName: "keepsmith-agent-staging-20261001T123013Z.abcd123-linux-amd64",
			wantVars: map[string]string{
				"ami_name":        "keepsmith-agent-staging-20261001T123013Z.abcd123-linux-amd64",
				"environment":     "staging",
				"build_timestamp": "20261001T123013Z",
				"git_sha":         "abcd123",
			},
		},
		{
			name:     "development OpenBao AMI",
			builder:  nonProductionOpenBaoBuilder(t, "development", "2.7.0", "abcd123"),
			wantName: "keepsmith-openbao-2.7.0-development-20261001T123013Z.abcd123-linux-amd64",
			wantVars: map[string]string{
				"ami_name":         "keepsmith-openbao-2.7.0-development-20261001T123013Z.abcd123-linux-amd64",
				"environment":      "development",
				"build_timestamp":  "20261001T123013Z",
				"git_sha":          "abcd123",
				"software_version": "2.7.0",
			},
		},
		{
			name:     "development agent AMI",
			builder:  nonProductionAgentBuilder(t, "development", "abcd123"),
			wantName: "keepsmith-agent-development-20261001T123013Z.abcd123-linux-amd64",
			wantVars: map[string]string{
				"ami_name":        "keepsmith-agent-development-20261001T123013Z.abcd123-linux-amd64",
				"environment":     "development",
				"build_timestamp": "20261001T123013Z",
				"git_sha":         "abcd123",
			},
		},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			assert.Equal(t, tc.wantName, tc.builder.AMIName())
			assert.Equal(t, tc.wantVars, tc.builder.Variables())
		})
	}
}

var timestamp = time.Date(2026, 10, 1, 12, 30, 13, 123, time.UTC)

func productionBuilder(t *testing.T, tag, gitSHA string) *ami.Builder {
	t.Helper()

	builder, err := ami.NewProductionBuilder(tag, gitSHA, timestamp)
	require.NoError(t, err)

	return builder
}

func nonProductionOpenBaoBuilder(t *testing.T, environment, softwareVersion, gitSHA string) *ami.Builder {
	t.Helper()

	builder, err := ami.NewNonProductionOpenBaoBuilder(environment, softwareVersion, gitSHA, timestamp)
	require.NoError(t, err)

	return builder
}

func nonProductionAgentBuilder(t *testing.T, environment, gitSHA string) *ami.Builder {
	t.Helper()

	builder, err := ami.NewNonProductionAgentBuilder(environment, gitSHA, timestamp)
	require.NoError(t, err)

	return builder
}
