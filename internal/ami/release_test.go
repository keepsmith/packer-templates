// SPDX-License-Identifier: MPL-2.0

package ami_test

import (
	"testing"

	"github.com/keepsmith/packer-templates/internal/ami"
	"github.com/stretchr/testify/assert"
)

func TestShouldMarkReleaseLatest(t *testing.T) {
	testCases := []struct {
		name      string
		tag       string
		published []string
		want      bool
	}{
		{
			name:      "first stable OpenBao release",
			tag:       "openbao-2.7.4-r1",
			published: []string{"v0.11.0", "agent-r2", "openbao-2.8.0-rc.1-r1"},
			want:      true,
		},
		{
			name:      "newer version wins even with a lower image revision",
			tag:       "openbao-2.10.0-r1",
			published: []string{"openbao-2.9.9-r10"},
			want:      true,
		},
		{
			name:      "higher revision wins within the same version",
			tag:       "openbao-2.7.4-r10",
			published: []string{"openbao-2.7.4-r9"},
			want:      true,
		},
		{
			name:      "older version backfill",
			tag:       "openbao-2.7.3-r99",
			published: []string{"openbao-2.7.2-r1", "agent-r3", "openbao-2.7.4-r1"},
		},
		{
			name:      "older revision backfill",
			tag:       "openbao-2.7.4-r2",
			published: []string{"openbao-2.7.4-r3"},
		},
		{
			name:      "already published tag",
			tag:       "openbao-2.7.4-r1",
			published: []string{"openbao-2.7.4-r1"},
		},
		{
			name: "agent AMI",
			tag:  "agent-r1",
		},
		{
			name: "OpenBao prerelease",
			tag:  "openbao-2.8.0-rc.1-r1",
		},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			assert.Equal(t, tc.want, ami.ShouldMarkReleaseLatest(tc.tag, tc.published))
		})
	}
}
