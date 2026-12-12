# Your own agents, through GitOps

Put one YAML file per agent in this folder and push. ArgoCD (Application `agents`) applies every `*.yaml` file here as it is; removing a file removes the agent.

```bash
cp k8s-agent.yaml my-agent.yaml         # start from the example, change metadata.name and the rest
CLUSTER=platform ./bootstrap/push-to-gitea.sh   # from course/platform; or git push, if your Platform repo is on GitHub
kubectl get agents -n kagent              # Ready=True after the sync
task chat AGENT=my-agent TASK="Hi"
```

Rules for a file here:

- Any kagent object in the namespace `kagent`: Agent, AgentTemplate, ModelConfig, RemoteMCPServer, EgressPolicy. Several objects in one file are separated by `---`.
- No secrets. A ModelConfig names the Secret `agentgateway-virtual-keys`, which the Platform makes.
- Name tool servers that go through agentgateway: `kagent-tools`, `kagent-api-tools`, `langfuse`, `gitea` (with the Gitea in the cluster), and `github` when it is on.
- The file is not a Helm template: write plain YAML.

The agent `agent-builder` writes such a file for you. With the Gitea in the cluster it commits the file to this folder of the Platform repo itself, and that is the only way it creates an agent (it has no tool that writes to the cluster); `push-to-gitea.sh` copies such files into your working tree before it pushes, so they are not lost. An agent that someone applied to the cluster by hand is not in Git and is lost with the cluster.
