<!-- markdownlint-disable MD041 -->
<p align="center">
  <img src="./docs/repo.png" alt="diagram" width="250" height="250">
</p>

<div align="center">

</div>

<div align="center">

# [Moo's Pasture](https://github.com/ProfMoo/home)

A [onedr0p home-ops](https://github.com/onedr0p/home-ops) inspired project, with some [ProfMoo](https://github.com/ProfMoo) sprinkled in.

</div>

<div align="center">

[![Talos](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Ftalos_version&style=for-the-badge&logo=talos&logoColor=white&color=blue&label=%20)](https://talos.dev)&nbsp;&nbsp;
[![Kubernetes](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fkubernetes_version&style=for-the-badge&logo=kubernetes&logoColor=white&color=blue&label=%20)](https://kubernetes.io)&nbsp;&nbsp;
[![Flux](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fflux_version&style=for-the-badge&logo=flux&logoColor=white&color=blue&label=%20)](https://fluxcd.io)&nbsp;&nbsp;
[![Renovate](https://img.shields.io/github/actions/workflow/status/onedr0p/home-ops/renovate.yaml?branch=main&label=&logo=renovatebot&style=for-the-badge&color=blue)](https://github.com/onedr0p/home-ops/actions/workflows/renovate.yaml)

</div>

<div align="center">

[![Age-Days](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_age_days&style=flat-square&label=Age)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Uptime-Days](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_uptime_days&style=flat-square&label=Uptime)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Node-Count](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_node_count&style=flat-square&label=Nodes)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Pod-Count](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_pod_count&style=flat-square&label=Pods)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![CPU-Usage](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_cpu_usage&style=flat-square&label=CPU)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Memory-Usage](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_memory_usage&style=flat-square&label=Memory)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Power-Usage](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_power_usage&style=flat-square&label=Power)](https://github.com/kashalls/kromgo)&nbsp;&nbsp;
[![Alerts](https://img.shields.io/endpoint?url=https%3A%2F%2Fkromgo.drmoo.io%2Fcluster_alert_count&style=flat-square&label=Alerts)](https://github.com/kashalls/kromgo)

</div>

---

## Overview

A mono-repository for my homelab Kubernetes cluster. I strictly adhere to Infrastructure as Code (IaC) and GitOps practices using OSS tools like Kubernetes, OpenTofu, Talos, Flux, Renovate, and GitHub Actions.

<p align="center">
  <img src="./docs/diagram.drawio.png" alt="diagram" width="500" height="500">
</p>

### Infrastructure

I use [Talos](https://github.com/siderolabs/talos), [OpenTofu](https://opentofu.org/), and [Proxmox](https://github.com/proxmox) to spin up Kubernetes in a GitOps fashion in [this directory](./infrastructure).

Proxmox, a VM-management and hypervisor technology, is used to spin up VMs on the compute bare-metal rack servers. These raw VMs are bootstrapped via OpenTofu with Talos configuration(s) that create a functional Kubernetes cluster with the initial cluster components (such as Flux) already deployed.

### Kubernetes

I configure Kubernetes with GitOps via [Flux](https://github.com/fluxcd/flux2). The Flux controllers scans the [kubernetes](./kubernetes/) directory for `kustomization` files to apply to the cluster.

### Hardware

<details>
  <summary>Click here to see my server rack</summary>

  <img src="./docs/rack.jpg" align="center" width="550px" alt="rack" />
</details>

From top to bottom...

| Device                      | CPU | OS Disk Size | Data Disk Size                  | Ram  | OS            | Function                |
|-----------------------------|-----|--------------|---------------------------------|------|---------------|-------------------------|
| UniFi UDM Pro              | -   | -            | -                       | -    | -             | Router & Gateway            |
| UniFi USW 24 PoE | -   | -            | -                               | -    | -             |  Switch        |
| UniFi Patch Panel | -   | -            | -                               | -    | -             |  Patch Panel        |
| [SuperMicro SYS-6028U-TR4T+](https://www.supermicro.com/en/products/system/2u/6028/sys-6028u-tr4t_.php)   | 56   |  1x512GB SSD      | 2x512GB SSD (k8s nodes) / 1x512GB SSD (`rook-ceph`) | 126GB | Proxmox         | Compute              |
| [SuperMicro SYS-6028U-TR4T+](https://www.supermicro.com/en/products/system/2u/6028/sys-6028u-tr4t_.php)   | 56   |  1x512GB SSD      | 2x512GB SSD (k8s nodes) / 3x512GB SSD (`rook-ceph`) | 256GB | Proxmox         | Compute              |
| Dell PowerEdge R530         |  20  | 1x512GB SSD      | 2x512GB SSD (k8s nodes) / 4x512GB SSD (`rook-ceph`)     | 156GB | Proxmox | Compute     |
| Old Custom Build         | 4   | 1x2TB HDD      | 1x2TB HDD     | 16GB | Proxmox | Compute     |
| [SuperMicro CSE-847BE1C12-R1K68LPB4](https://www.supermicro.com/en/products/chassis/4u/847/sc847be1c12-r1k68lpb4) | 2x Intel Xeon E5-2640 v4 2.4GHz 10-Core CPU | 1 x 480GB SSD | 64GB | - | Proxmox | Storage |
| [TrueNas Mini R](https://www.truenas.com/blog/meet-the-mini-r/)         | 8   | Internal SATA DOMs      | 6x22TB HDD     | 32GB | TrueNAS Scale | Storage     |
| UniFi USP PDU Pro           | -   | -            | -                               | -    | -             | PDU                     |
| [Eaton 5PX1500RT - 1500VA](https://www.eaton.com/us/en-us/skuPage.5PX1500RT.html)             | -  | -            | -                               | -    | -             | UPS                     |

---

## Inspirations

The [home-operations Discord group](https://discord.gg/home-operations) has been a huge inspiration for this repository. In particular, the repos by [onedr0p](https://github.com/onedr0p/home-ops), [bjw-s](https://github.com/bjw-s/home-ops), and [buroa](https://github.com/buroa/k8s-gitops).

One major change from the typical home-operations setup is that I configured Kubernetes inside VMs instead of bare-metal. For that modification, I drew great inspiration from the two repos [here](https://github.com/zimmertr/TJs-Kubernetes-Service) and [here](https://github.com/kubebn/talos-proxmox-kaas).

## Local Dev

Install [mise](https://mise.jdx.dev/) and run these commands from the repo root:

```sh
mise trust
mise install
mise exec -- task --list
```

[Activate mise](https://mise.jdx.dev/getting-started.html#activate-mise) in your shell to run commands directly, or prefix them with `mise exec --`.
Run `mise exec -- task l:lint` to check the repo.

In VS Code or Cursor, install the recommended extensions and reload the window.
The mise extension updates `PATH` and creates local tool links in `.vscode/mise-tools/`.
If an extension starts before mise loads, quit the editor and launch it with `mise exec -- code .` or `mise exec -- cursor .`.

For `browse-pvc` and `node-shell`, run `mise exec -- krew install browse-pvc node-shell` and add `${KREW_ROOT:-$HOME/.krew}/bin` to `PATH`.
Container builds also require a running Docker engine and the Buildx plugin.
