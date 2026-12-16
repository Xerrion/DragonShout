# DragonShout development tasks

# List available recipes
default:
    @just --list

# Run busted test suite
test:
    mise run test

# Run luacheck linter
lint:
    mise run lint
