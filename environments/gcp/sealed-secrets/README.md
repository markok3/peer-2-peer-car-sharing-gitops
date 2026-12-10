# Sealed Secrets of the GKE cluster (step 12 v9)

Every Secret the cluster needs, encrypted with the public key of its Sealed Secrets controller (`kubeseal`), so they can
live in Git: only that controller can open them. How to make or change one: the README's "GKE" section.
