# Firewall configuration (sanitized) — MD05 SS10 Bai 04

Files in this directory reproduce the **assignment-specific** Docker-aware firewall policy.

- `ss10-docker-firewall.sh` — idempotent script installed as `/usr/local/sbin/ss10-docker-firewall`.
- `ss10-docker-firewall.service` — oneshot systemd unit (`RemainAfterExit=yes`, enabled at boot).
- `ss10-bai-04-firewall.conf` — drop-in for `docker.service.d` with `ExecStartPost`, so rules are reapplied after every Docker start/restart.

## Custom chain

`SS10_UFW_DOCKER` is created and jumped to from the top of Docker's `DOCKER-USER` chain:

1. `ctstate ESTABLISHED,RELATED` → ACCEPT (preserves responses, outbound DNS, image pulls).
2. `-i enp1s0 -p tcp -m conntrack --ctorigdstport 8080` → ACCEPT.
3. `-i enp1s0 -p tcp -m conntrack --ctorigdstport 8081` → DROP.
4. `-i enp1s0` → DROP (default deny for other externally initiated published ports).
5. RETURN.

The ingress interface `enp1s0` is guest-specific; adjust it if the VM interface changes.
`ctorigdstport` is required because published ports are DNATed to container port 80 before `DOCKER-USER`.

## Authorizing a new published port in a future assignment

1. Add `sudo ufw allow <port>/tcp` for readability.
2. Insert an ACCEPT rule for that original destination port **before** the default `-i enp1s0 -j DROP` rule in the script.
3. Re-run `sudo /usr/local/sbin/ss10-docker-firewall` and restart the demo container.

Do not simply rely on UFW: Docker-published ports bypass UFW's INPUT path.

## Rollback / removal

```bash
sudo iptables -D DOCKER-USER -j SS10_UFW_DOCKER 2>/dev/null || true
sudo iptables -F SS10_UFW_DOCKER 2>/dev/null || true
sudo iptables -X SS10_UFW_DOCKER 2>/dev/null || true
sudo rm -f /etc/systemd/system/docker.service.d/ss10-bai-04-firewall.conf
sudo rm -f /etc/systemd/system/ss10-docker-firewall.service
sudo rm -f /usr/local/sbin/ss10-docker-firewall
sudo systemctl daemon-reload
sudo ufw --force reset && sudo ufw --force disable
```

Root-owned original backups were kept on the guest at
`/root/ss10-bai-04-firewall-backup-20261130-040938/` (not committed).
