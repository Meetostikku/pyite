# PYITE: settings for NetBox in a lab node (images/netbox). A lab NetBox has no route out of the lab, and
# nothing may try to reach the Internet at lab time, so every feature that calls out is off. netbox-docker loads
# every .py file in /etc/netbox/config after configuration.py, and the last one loaded wins: this file.
# Each setting is described in NetBox's own documentation (in the image: /opt/netbox/docs/configuration/).

# system.md: "for NetBox deployments which do not have Internet access. This will disable miscellaneous
# functionality which depends on access to the Internet" (the plugin catalog, news feeds, census, release check).
ISOLATED_DEPLOYMENT = True

# miscellaneous.md: census reporting sends "a single HTTP request each time a worker starts"; False opts out.
CENSUS_REPORTING_ENABLED = False

# miscellaneous.md: the repository checked for new releases; None disables the check (also NetBox's default).
RELEASE_CHECK_URL = None

# miscellaneous.md: NetBox Copilot, an assistant whose script loads from netboxlabs.ai; off for every user.
COPILOT_ENABLED = False
