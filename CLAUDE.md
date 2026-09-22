# CLAUDE.md

## General Principles

Do not assume existing code, configuration, documentation, or workflows are correct. Question unclear or outdated patterns and improve them when appropriate

Prioritize, in order:

1. Correctness
2. Security
3. Reliability
4. Performance
5. Readability
6. Maintainability
7. Simplicity

Implement the smallest complete solution. Do not add speculative features, unnecessary abstractions, or configuration that was not requested

If the task is ambiguous or has materially different interpretations, state the assumptions and ask for clarification before making changes

Prefer standard tools, official integrations, and established conventions over custom implementations

Keep changes focused. Avoid unrelated refactoring unless it is necessary for correctness, security, or maintainability

## Comments and Documentation

Do not add comments unless they are necessary to explain complex reasoning, document a required tool directive, suppress a specific check, or track a genuine follow-up task

Comments must be concise and explain why something is necessary, not restate what the code does

Update relevant documentation when behavior, configuration, interfaces, workflows, or operational procedures change

## Testing and Validation

When adding a feature, add meaningful tests that verify the intended behavior

When fixing a bug, add a regression test that fails without the fix and succeeds with it

Do not add tests solely to increase coverage. Tests must provide useful failure signals

Run the relevant tests, linters, formatters, validators, and build or deployment checks before finishing

If a required check cannot be run, explain why and identify what remains unverified

## Security and Secrets

Never commit secrets, credentials, private keys, tokens, or sensitive customer information

Use environment variables, secret managers, or local configuration files for sensitive values

Do not include secrets in chat messages, commits, issues, pull requests, logs, or documentation

Do not add names of customers or private organizations to public code, documentation, issues, or pull requests unless explicitly required

Never pipe remote content directly into a shell

For downloaded tools and artifacts:

- Pin versions explicitly
- Use official sources
- Download to a file before execution
- Verify checksums or signatures when available
- Avoid URLs using `latest`, `stable`, or other floating version labels

Review permissions, exposed services, network access, and default credentials when changing infrastructure or deployment configuration

## Development Environment

This repository is a part of devcontainer

## Repository and Git Workflow

Inspect the repository status before starting work but do not use `git pull` or `git push`

Preserve existing uncommitted changes. Do not overwrite, reset, or discard them without explicit permission

Synchronize with the relevant remote branch before starting when it is safe to do so. Do not overwrite local work while synchronizing

Follow the repository's existing branch and pull request conventions

Use Conventional Commits when creating commit messages or pull request titles

Do not create commits, tags, branches, releases, or pull requests unless explicitly requested

Do not add tool or assistant attribution to commits, pull requests, issues, comments, or documentation

Keep pull request descriptions synchronized with the changes

Reference issue or ticket identifiers only when they are provided. Never invent identifiers

## Code and Configuration Quality

Prefer clear, direct solutions over clever or highly abstract designs

Use early exits and small, focused units of work where they improve readability

Prefer dependency injection over hard-coded external dependencies when testing or substitution is needed

Avoid deeply nested logic, oversized files, god objects, and unnecessary file sprawl

Validate external input at system boundaries

Handle expected failures explicitly and preserve useful error context

Do not hide errors, weaken security checks, or suppress validation failures without a documented reason

Preserve backward compatibility unless the task explicitly allows breaking changes

For infrastructure and automation, make operations repeatable, idempotent, observable, and safe to retry

## Human-Facing Text

Use clear, plain engineering language

Do not use emojis or decorative wording

Avoid exaggerated claims and unnecessary verbosity

Use normal punctuation and complete sentences

Do not describe generated work as human-authored when it was not

For public-facing text, remove private context, internal names, and sensitive implementation details

## Completion Checklist

Before finishing:

- Review the complete diff
- Check for accidental secrets or generated files
- Run relevant validation commands
- Verify documentation and configuration are consistent
- Report assumptions, limitations, and failed checks
