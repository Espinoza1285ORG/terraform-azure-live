# gitops/dev

ArgoCD installs every Application file in this folder into the dev cluster
(the root Application in `dev/platform/argocd-apps`). A change merged to `main`
is applied within a few minutes; a removed file removes its app.

| File | Installs | Namespace |
|---|---|---|
| `prometheus.yaml` | Prometheus: metrics, kept 1 day, no Alertmanager or Pushgateway | `monitoring` |
| `loki.yaml` | Loki: logs, one copy, temporary storage (lost on restart) | `monitoring` |
| `alloy.yaml` | Grafana Alloy: reads every pod's logs and sends them to Loki | `monitoring` |
| `grafana.yaml` | Grafana: dashboards, with Prometheus and Loki already connected | `monitoring` |
| `python-demo-app.yaml` | **View only**: shows the app; CD keeps deploying it | `python-demo-app` |

Each tool is the **official Helm chart** at an exact version, with **our own
settings** in `values/<app>.yaml`. The Application has two sources: the chart,
and this repo (`ref: values`) for the values file. ArgoCD renders the chart with
our values and applies the result, so `helm list -n monitoring` is empty: ArgoCD
keeps track of these apps, not Helm. The root Application doesn't read
subfolders, so the files in `values/` are never applied on their own.

Every chart version is exact. Settings are kept small so everything fits next
to the app on the dev `apppool` node.
