#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Creates local secrets and configuration in .env and data/ (both ignored).

  ./setup.py                      all bridges to real services
  ./setup.py simulated telegram   only these; "simulated" is an invented service

Needs Docker and openssl. Refuses to overwrite existing data.
"""
import os
import secrets
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE / "data"
BRIDGES = ("whatsapp", "signal", "telegram", "meta", "instagram", "linkedin", "discord")
PROGRAMS = {"instagram": "/usr/bin/mautrix-meta", "simulated": "/usr/bin/bridge"}  # see compose.yaml


def secret():
    return secrets.token_hex(32)


def render(template, values):
    text = (HERE / "config" / template).read_text()
    for key, value in values.items():
        text = text.replace(f"@{key}@", str(value))
    return text


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def compose_run(service, *arguments, entrypoint):
    subprocess.run(["docker", "compose", "run", "--rm", "--no-deps",
                    "--entrypoint", entrypoint, service, *arguments],
                   cwd=HERE, check=True, stdout=subprocess.DEVNULL)


def create_certificate():
    folder = DATA / "tls"
    folder.mkdir(parents=True)
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
        "-subj", "/CN=matrix.test", "-addext", "subjectAltName=DNS:matrix.test",
        "-keyout", DATA / "synapse/tls.key", "-out", folder / "matrix.test.crt",
    ], check=True, stderr=subprocess.DEVNULL)
    shutil.copy(folder / "matrix.test.crt", DATA / "synapse/tls.crt")


def create_bridge(service, password, double_puppet_token):
    values = {
        "SERVICE": service, "DATABASE_PASSWORD": password,
        "PROVISIONING_SECRET": secret(), "PICKLE_KEY": secret(),
        "DOUBLE_PUPPET_TOKEN": double_puppet_token,
    }
    if service == "discord":
        config = render("discord.yaml.in", values)
    else:
        config = render("bridge.yaml.in", values) + render(f"network/{service}.yaml", {})
    write(DATA / service / "config.yaml", config)
    # The bridge itself creates the tokens and the matching registration.
    compose_run(service, "-g", "-c", "/data/config.yaml", "-r", "/data/registration.yaml",
                entrypoint=PROGRAMS.get(service, f"/usr/bin/mautrix-{service}"))
    shutil.copy(DATA / service / "registration.yaml",
                DATA / f"synapse/registrations/{service}.yaml")


def main():
    bridges = tuple(dict.fromkeys(sys.argv[1:])) or BRIDGES
    unknown = set(bridges) - {*BRIDGES, "simulated"}
    if unknown:
        sys.exit(f"No such bridge: {', '.join(sorted(unknown))}")
    if DATA.exists() or (HERE / ".env").exists():
        sys.exit("data/ or .env exists already. README.md says how to start over.")
    os.umask(0o077)
    database = secret()
    double_puppet_token = secret()
    passwords = {service: secret() for service in bridges}

    write(HERE / ".env", f"POSTGRES_PASSWORD={database}\nRUN_AS={os.getuid()}:{os.getgid()}\n"
          f"COMPOSE_PROFILES={','.join(bridges)}\n")
    write(DATA / "postgres/bridges.sql", "".join(
        f"CREATE ROLE {name} LOGIN PASSWORD '{password}';\nCREATE DATABASE {name} OWNER {name};\n"
        for name, password in passwords.items()))
    # Read by the postgres user inside the container.
    (DATA / "postgres").chmod(0o755)
    (DATA / "postgres/bridges.sql").chmod(0o644)

    write(DATA / "synapse/homeserver.yaml", render("homeserver.yaml.in", {
        "POSTGRES_PASSWORD": database, "REGISTRATION_SECRET": secret(),
        "MACAROON_SECRET": secret(), "FORM_SECRET": secret(),
        "REGISTRATIONS": "\n".join(f"  - /data/registrations/{name}.yaml" for name in bridges)}))
    write(DATA / "synapse/log.yaml", render("log.yaml", {}))
    write(DATA / "synapse/registrations/doublepuppet.yaml", render("doublepuppet.yaml.in", {
        "DOUBLE_PUPPET_TOKEN": double_puppet_token, "DOUBLE_PUPPET_HS_TOKEN": secret()}))
    create_certificate()
    for service in bridges:
        create_bridge(service, passwords[service], double_puppet_token)
    compose_run("synapse", "-m", "synapse.app.homeserver", "--generate-keys",
                "-c", "/data/homeserver.yaml", entrypoint="python")
    print("Ready. Start with: docker compose up -d --wait")


if __name__ == "__main__":
    main()
