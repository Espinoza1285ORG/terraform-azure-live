# gitops/dev

ArgoCD installs every Application file in this folder into the dev cluster
(the root Application in `dev/platform/argocd-apps`). A change merged to `main`
is applied within a few minutes; a removed file removes its app.

| File | Installs | Namespace |
|---|---|---|
| `kube-prometheus-stack.yaml` | Prometheus Operator, Prometheus (1 day), Alertmanager, Grafana with dashboards, kube-state-metrics, node-exporter, standard alert rules | `monitoring` |
| `loki.yaml` | Loki: logs, one copy, temporary storage (lost on restart) | `monitoring` |
| `alloy.yaml` | Grafana Alloy: reads every pod's logs and sends them to Loki | `monitoring` |
| `python-demo-app.yaml` | **View only**: shows the app; CD keeps deploying it | `python-demo-app` |

Each tool is the **official Helm chart** at an exact version, with **our own
settings** in `values/<app>.yaml`. The Application has two sources: the chart,
and this repo (`ref: values`) for the values file. ArgoCD renders the chart with
our values and applies the result, so `helm list -n monitoring` is empty: ArgoCD
keeps track of these apps, not Helm. The root Application doesn't read
subfolders, so the files in `values/` are never applied on their own.

Every chart version is exact. Settings are kept small. Everything in
`monitoring` runs on the `obspool` node pool: each values file sets the
nodeSelector `workload=observability` and a toleration for the pool's taint.
node-exporter is a DaemonSet and runs on every node.
