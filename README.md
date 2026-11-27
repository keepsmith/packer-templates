# Packer templates

This repo contains [Packer](https://github.com/hashicorp/packer) templates used by
[Keepsmith](https://www.keepsmith.io) in customer stacks.

Packer templates are used to build the base AMIs used to deploy stacks to (for example) Amazon EC2 instances.

Each template lives in its own directory, e.g. `openbao-aws/` and `agent-aws/`, each buildable independently
(`mise run build <template-dir>`).

## Security

To report a security vulnerability to Keepsmith, see [Security](https://www.keepsmith.io/security).

## License

[Mozilla Public License 2.0](LICENSE)

## Contact

You can reach us via support at keepsmith.io.
