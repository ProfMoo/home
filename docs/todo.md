# TODO

1. [X] Remove unnecessary Grafana dashboards.
   1. [X] Fix Grafana. Lots of dashboards were broken with a recent upgrade.
2. [X] ~~Setup TrueNAS storage~~. Actually, just do Ceph/Rook with Volsync natively on the nodes for PVCs.
3. [X] Move over all applications from windows machine:
   1. [X] Jellyfin (needs GPU)
   2. [X] Roon (might need a completely different setup to accomplish this)
   3. [X] Factorio (need to figure out filesystem permission issue)
4. [X] Switch over to use local storage and volsync to my TrueNas cluster instead of the democratic-csi storage class.
5. [X] Fix my beets path using a [SQLite query to update library paths](https://discourse.beets.io/t/library-db-still-has-old-path-after-moving-collection-to-a-new-location/2331).
   1. [X] Consider standing up a little IDE (similar to what I have for HASS) that I can run beets queries in and modify the SQLite DB.
   2. [ ] Or maybe I just move to `wrtag`. Tired of beets - too finicky.
6. [X] Migrate to Flux Operator using [this PR](https://github.com/onedr0p/home-ops/pull/8624) as a guide.
7. [X] System Upgrade Controller (use Tuppr).
8. [ ] Work on preemptions for k8s so that the most important pods are always scheduled.
9. [X] Move fluxtomization to specific namespaces instead of having them all in `flux-system`
   1. [X] Also do this for OCI Resources (i.e. Helm charts) (<https://github.com/onedr0p/home-ops/pull/8706>)
   2. [X] Move bootstrap to values.yaml (<https://github.com/onedr0p/home-ops/pull/9671>)
10. [x] Fix renovate so that I actually get a net benefit from the tool.
11. [X] ~~Add the Cloudflare `minecraft.drmoo.io` DNS record to TF (or try the TF operator!!!). It's currently manually entered on the CF website.~~ Used the `DNSEndpoint` from `external-dns`.
    1. [X] Move Minecraft svcs off of Nodeport to use L2 cilium.
       1. [X] Use [this mc router](https://github.com/itzg/mc-router) to cleanly expose the MC servers on various hostnames
    2. [X] I like the [mc-router DNS endpoint example](https://github.com/joryirving/home-ops/blob/9d327c98f5bb1f97e21bbb522258b112609e76c0/kubernetes/apps/base/games/minecraft/mc-router/dnsendpoint.yaml#L2). Very clean.
12. [ ] Improve Jellyfin navigation using the [music video organization guide](https://github.com/mystoragebox/Jellyfin-Music-Video-Tutorial).
13. [X] Replace qbtools with tqm. qbtools is deprecated per [this README](https://github.com/buroa/qbtools).
14. [X] Manage CoreDNS in Flux. See onedr0p's [Talos machine config](https://github.com/onedr0p/home-ops/blob/5899f27553d145b40d029be4eb34d8e254a7cc23/talos/machineconfig.yaml.j2#L147) and [CoreDNS Kustomization](https://github.com/onedr0p/home-ops/blob/5899f27553d145b40d029be4eb34d8e254a7cc23/kubernetes/apps/kube-system/coredns/ks.yaml#L23).
15. [X] Add spegel for more stable image pulling
16. [ ] Read [this](https://blog.nfreak.tv/music-stack/) and revamp music perhaps?
17. [X] Replace ingress with Gateway API
18. [X] For k8s 1.34 upgrade, check [this message](https://discord.com/channels/673534664354430999/942576972943491113/1410643392785944708).
19. [X] ~~Setup automatic transcoding for Jellyfin videos.~~
    1. Won't actually do this. Instead, I've been working on downloading videos that work well on my streamer.
20. [ ] Move ALL STORAGE to Ceph -> bye bye TrueNAS.
    1. [X] Finally figure out why some of the PGs won't replicate to the 3rd instance :thinking:
21. [ ] Add NUT monitoring to my power sources
22. [X] Add unpoller
23. [ ] Move to the bridge networking setup on my raw boxes. This way, multiple actual network cards back up the same network interface and I'm more resilient to failures.
24. [ ] Add multus so I can add Roon to k8s and finally have all my running processes in k8s.
    1. [ ] Also HomeAssistant in my home network.
25. [X] Add GPU support to my cluster.
    1. [X] [Example PR #9780](https://github.com/onedr0p/home-ops/pull/9780).
    2. [X] [Changes in PR #9793](https://github.com/onedr0p/home-ops/pull/9793/files).
26. [ ] Actually use Lidarr to download new music?
27. [X] Fix kromgo
28. [X] Ensure flux takes over the CRDs that come from the Helmfile
29. [X] [Quiet Dell PowerEdge fans via IPMI](https://blog.hessindustria.com/quiet-fans-on-dell-poweredge-servers-via-ipmi/)
30. [X] Setup alert for when my secrets aren't syncing from Bitwarden. Might need an external-secrets metrics exporter.
31. [ ] Add push alerts back to my phone/somewhere. Pushover costs money, perhaps there is a self-hosted alternative?
32. [X] Add alert for when the CPU is getting too hot on the server rack
    1. [ ] And alerts generally for the hardware
33. [ ] Figure out a clean way to bootstrap the core 2 secrets into `kube-system`. The problem I ran into was: Create just cilium -> bootstrap secrets -> don't exist. Would be simpler.
    1. [ ] Is it possible to automate the initial secret creation?
34. [ ] Add linting/formatting to CI
35. [ ] Use [this](https://www.youtube.com/watch?v=kcWIX7ihUxU) smartplug in the home?
36. [X] ~~Apparently tuppr might not work because I spread out the volsync so much that there is never an open window. Fix that~~. Actual problem was Rook/Ceph instability due to crashing k8s nodes. Fixed w/ Numa fix.
37. [X] Ensure Rook breaking changes in 1.20 still work for me. <https://rook.github.io/docs/rook/v1.20/Upgrade/rook-upgrade/#supported-versions>
38. [ ] Setup smartctl to check on health of drives -> setup alerts for this
39. [ ] Upgrade rest of Proxmox nodes to 8.4 (or 9+)
40. [ ] Make bios changes that I made to `moody-good` across the board?
    1. [ ] Which ones? It's all defined in [GPU.md](GPU.md). Need to align BIOS settings in that doc and PVE versions.
41. [ ] Setup Home-Assistant for real
    1. [ ] Get fan setup
    2. [ ] Get AC upstairs setup
    3. [ ] Get blinds to actually use it
