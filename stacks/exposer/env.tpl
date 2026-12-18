# Edge stack secrets, filled in from the vault at deploy time.

# CrowdSec LAPI key shared by the crowdsec agent and its firewall bouncer (openssl rand -hex 32).
CROWDSEC_BOUNCER_KEY={{vault:EXPOSER__CROWDSEC_BOUNCER_KEY}}
