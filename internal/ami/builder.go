// SPDX-License-Identifier: MPL-2.0

package ami

import (
	"fmt"
	"regexp"
	"time"
)

// Builder prepares an AMI build.
type Builder struct {
	template        string
	environment     string
	softwareVersion string // zero value for agent
	revision        string // zero value for non-production builds
	gitSHA          string
	timestamp       string
}

var softwareVersionPattern = regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$`)
var openBaoTagPattern = regexp.MustCompile(`^openbao-(.+)-r([1-9][0-9]*)$`)
var agentTagPattern = regexp.MustCompile(`^agent-r([1-9][0-9]*)$`)

const namePrefix = "keepsmith"
const nameSuffix = "linux-amd64"
const timestampFormat = "20060102T150405Z"

// NewProductionBuilder creates a new Builder from a git tag.
func NewProductionBuilder(tag string, gitSHA string, timestamp time.Time) (*Builder, error) {
	if match := openBaoTagPattern.FindStringSubmatch(tag); match != nil && softwareVersionPattern.MatchString(match[1]) {
		return &Builder{
			template:        "openbao",
			environment:     "production",
			softwareVersion: match[1],
			revision:        match[2],
			gitSHA:          gitSHA,
			timestamp:       timestamp.Format(timestampFormat),
		}, nil
	}

	if match := agentTagPattern.FindStringSubmatch(tag); match != nil {
		return &Builder{
			template:    "agent",
			environment: "production",
			revision:    match[1],
			gitSHA:      gitSHA,
			timestamp:   timestamp.Format(timestampFormat),
		}, nil
	}

	return nil, fmt.Errorf("invalid tag: %q", tag)
}

// NewNonProductionOpenBaoBuilder creates a new OpenBao Builder from the
// specified parameters.
func NewNonProductionOpenBaoBuilder(environment, softwareVersion, gitSHA string, timestamp time.Time) (*Builder, error) {
	if environment != "staging" && environment != "development" {
		return nil, fmt.Errorf("invalid environment: %q", environment)
	}

	if !softwareVersionPattern.MatchString(softwareVersion) {
		return nil, fmt.Errorf("invalid software version: %q", softwareVersion)
	}

	return &Builder{
		template:        "openbao",
		environment:     environment,
		softwareVersion: softwareVersion,
		gitSHA:          gitSHA,
		timestamp:       timestamp.Format(timestampFormat),
	}, nil
}

// NewNonProductionAgentBuilder creates a new agent Builder from the specified
// parameters.
func NewNonProductionAgentBuilder(environment, gitSHA string, timestamp time.Time) (*Builder, error) {
	if environment != "staging" && environment != "development" {
		return nil, fmt.Errorf("invalid environment: %q", environment)
	}

	return &Builder{
		template:    "agent",
		environment: environment,
		gitSHA:      gitSHA,
		timestamp:   timestamp.Format(timestampFormat),
	}, nil
}

// Template returns the template, e.g. "openbao".
func (b *Builder) Template() string {
	return b.template
}

// AMIName returns the name of the AMI.
func (b *Builder) AMIName() string {
	switch b.template {
	case "openbao":
		return b.openBaoAMIName()
	case "agent":
		return b.agentAMIName()
	default:
		panic("unexpected template name: " + b.template)
	}
}

func (b *Builder) openBaoAMIName() string {
	switch b.environment {
	case "production":
		return fmt.Sprintf("%s-openbao-%s-r%s-%s", namePrefix, b.softwareVersion, b.revision, nameSuffix)
	case "staging", "development":
		return fmt.Sprintf("%s-openbao-%s-%s-%s.%s-%s", namePrefix, b.softwareVersion, b.environment, b.timestamp, b.gitSHA, nameSuffix)
	default:
		panic("unexpected environment: " + b.environment)
	}
}

func (b *Builder) agentAMIName() string {
	switch b.environment {
	case "production":
		return fmt.Sprintf("%s-agent-r%s-%s", namePrefix, b.revision, nameSuffix)
	case "staging", "development":
		return fmt.Sprintf("%s-agent-%s-%s.%s-%s", namePrefix, b.environment, b.timestamp, b.gitSHA, nameSuffix)
	default:
		panic("unexpected environment: " + b.environment)
	}
}

// Variables returns Packer variables to set for this build.
func (b *Builder) Variables() map[string]string {
	variables := map[string]string{
		"ami_name":        b.AMIName(),
		"environment":     b.environment,
		"build_timestamp": b.timestamp,
		"git_sha":         b.gitSHA,
	}

	if b.revision != "" {
		variables["image_revision"] = b.revision
	}

	if b.template == "openbao" {
		variables["software_version"] = b.softwareVersion
	}

	return variables
}
