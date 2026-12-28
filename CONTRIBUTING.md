# Contributing

Every change follows the same path: issue, branch, pull request into `staging`, then a release to `main`.

## 1. Pick an issue

Choose an issue from the `Ready` column of the [board](https://github.com/users/bradley2k19/projects/2). Check that everything it is blocked by is closed. If an issue lists a decision for the maintainer, get that decision before you write code.

If there is no issue for your change, open one first. Work on one issue at a time, and move it to `In Progress` when you start.

## 2. Create a branch

Start from the latest `staging`:

```sh
git switch staging
git pull
git submodule update --init
git switch -c feature/12-buy-ticket
```

Branch names follow `<type>/<issue-number>-<short-name>`, where type is `feature`, `fix`, `chore`, `docs` or `test`.

## 3. Make the change

- Write tests together with the feature. Cover the cases that should fail as well as those that should work.
- Use [Conventional Commits](https://www.conventionalcommits.org/), such as `feat: add buyTicket` or `test: cover late purchases`.
- Never commit secrets. This repository is public.

Before you push:

```sh
forge fmt
forge build
forge test
```

## 4. Open a pull request into `staging`

- Give it a Conventional Commit title. The squash merge can use it as the commit message.
- Fill in the template, and keep `Closes #<issue>` so that the issue closes on merge.
- Move the issue to `In Review`.
- Wait for the checks to pass.

The maintainer reviews and **squash merges** the pull request. GitHub then deletes the work branch.

Direct pushes to `staging` and `main` are blocked.

## 5. Release to `main`

1. Test the change on the staging deployment.
2. Open a pull request from `staging` into `main`. Pull requests from any other branch fail the `Allowed source branch` check.
3. The maintainer merges it with a **merge commit**. A squash merge would make the two histories diverge.
4. Tag the merge commit on `main` and create a GitHub release, for example `v1.0.0`.

`Closes #N` only works for merges into the default branch, `staging`. Close release issues by hand.

An urgent fix takes the same route: a `fix/` branch into `staging`, then a release.

## Changing dependencies

Pin each submodule in `lib/` to a release tag, update the version table in the README, and explain the reason in the pull request.

## Reporting a security problem

Do not open a public issue for a flaw in a live deployment. Contact the maintainer privately through their [GitHub profile](https://github.com/bradley2k19).
