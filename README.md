# Ecommerce Microservices

The backend of an e-commerce store, split into three microservices: customers, the product catalogue and orders. Each is an independent Express (JavaScript) service with one GET endpoint that returns sample data.

The services are built into Docker images, pushed to Amazon ECR by a Jenkins pipeline and run on an EC2 host behind an Nginx reverse proxy, which gives the store one API entry point.

| Service         | Responsibility           | Folder                     | Default port | Endpoint        |
| --------------- | ------------------------ | -------------------------- | ------------ | --------------- |
| User Service    | Store customers          | `services/user-service`    | 3001         | `GET /users`    |
| Product Service | Product catalogue        | `services/product-service` | 3002         | `GET /products` |
| Order Service   | Customer orders          | `services/order-service`   | 3003         | `GET /orders`   |

## Architecture

```
Commit / pull request -> GitHub --webhook--> Jenkins pipeline --push--> Amazon ECR (x3)
                                                                            |
                                                                          pull
                                                                            v
                       EC2 host (Ubuntu, Docker Compose, IAM instance role -> ECR)
                       +---------------------------------------------------+
                       |               Nginx reverse proxy :8080           |
                       |   user-service   product-service   order-service  |
                       +---------------------------------------------------+
```

## Structure

```
Jenkinsfile               CI/CD pipeline
docker-compose.yml        Runs the three services and Nginx
nginx/default.conf        Routes /api/<resource> to each service
services/
  <service-name>/
    Dockerfile
    package.json
    package-lock.json
    src/index.js
```

## Run with Docker Compose

Requires Docker with Docker Compose. Run from the repository root:

```bash
docker compose up -d --build --wait
```

Nginx is the only container published to the host (port 8080). It routes each common API path to a service:

| API path            | Forwarded to                    |
| ------------------- | ------------------------------- |
| `GET /api/users`    | `user-service:3001/users`       |
| `GET /api/products` | `product-service:3002/products` |
| `GET /api/orders`   | `order-service:3003/orders`     |

Any other path returns `404`.

```bash
curl http://localhost:8080/api/users
```

Compose reads these environment variables (or a `.env` file next to `docker-compose.yml`):

| Variable     | Default | Purpose                                                                 |
| ------------ | ------- | ----------------------------------------------------------------------- |
| `NGINX_PORT` | `8080`  | Host port Nginx is published on                                         |
| `IMAGE_TAG`  | `1.0.0` | Image version of the three services                                     |
| `REGISTRY`   | empty   | Image registry prefix, ending in `/`, e.g. `<account>.dkr.ecr.<region>.amazonaws.com/` |

Stop the stack:

```bash
docker compose down
```

## Run without Docker

Requires Node.js 20 or later. Run each service in its own terminal, starting from the repository root:

```bash
cd services/user-service
npm ci
npm start
```

Then call the endpoint:

```bash
curl http://localhost:3001/users
```

Set the `PORT` environment variable to change a service's port.

## CI/CD pipeline

The [Jenkinsfile](Jenkinsfile) runs on every push to GitHub (via webhook):

| Stage         | What it does                                                                                   |
| ------------- | ---------------------------------------------------------------------------------------------- |
| Checkout      | Checks out the commit and sets the image tag to `<build number>-<short commit>`, e.g. `42-a1b2c3d` |
| Validate      | Checks `docker-compose.yml`, that each service has a Dockerfile and lockfile, and the JavaScript syntax |
| Build         | Builds one image per service                                                                   |
| Tag           | Tags each image with the ECR name, as `<tag>` and `latest`                                     |
| Test          | Starts the whole stack in an isolated Compose project and calls every `/api/*` path through Nginx |
| Push to ECR   | Logs in to ECR and pushes all images                                                           |
| Deploy to EC2 | Copies the Compose and Nginx files to the host, pulls the new images and restarts the stack    |
| Verify        | Calls every `/api/*` path on the EC2 host's public address                                     |

Push, Deploy and Verify run only for the deploy branch (`main` by default). Other branches and pull requests stop after Test.

### Pipeline variables

| Variable             | Default       | Description                                       |
| -------------------- | ------------- | ------------------------------------------------- |
| `AWS_REGION`         | `ap-south-1`  | Region of the ECR repositories                    |
| `AWS_ACCOUNT_ID`     | empty         | AWS account that owns the ECR repositories        |
| `EC2_HOST`           | empty         | Public IP or DNS name of the EC2 host             |
| `EC2_USER`           | `ubuntu`      | SSH user on the host                              |
| `SSH_CREDENTIALS_ID` | `ec2-ssh-key` | Jenkins credential holding the host's SSH key     |
| `APP_PORT`           | `8080`        | Port Nginx is published on                        |
| `DEPLOY_BRANCH`      | `main`        | Branch that is pushed and deployed                |

They are set in the `environment` block at the top of the [Jenkinsfile](Jenkinsfile). Fill in `AWS_ACCOUNT_ID` and `EC2_HOST` before the first deployment; the Validate stage stops the build if they are empty on the deploy branch.

### Jenkins setup

1. Install the plugins: Pipeline, Git, GitHub, SSH Agent.
2. Give the Jenkins agent Docker with the Compose plugin, AWS CLI v2, `curl` and `ssh`. Add the `jenkins` user to the `docker` group.
3. Give the agent AWS permission to push to ECR, preferably through an IAM instance role (`ecr:GetAuthorizationToken` plus push actions on the three repositories).
4. Add the EC2 private key as a credential of type **SSH Username with private key**, with ID `ec2-ssh-key`.
5. Create a Pipeline (or Multibranch Pipeline) job using **Pipeline script from SCM**, pointing at this repository and `Jenkinsfile`.
6. In GitHub, add a webhook to `http://<jenkins-host>:8080/github-webhook/` for push events.

### EC2 host requirements

- Ubuntu with Docker, the Docker Compose plugin and AWS CLI v2; the `ubuntu` user in the `docker` group.
- An IAM instance role allowing ECR pulls (`ecr:GetAuthorizationToken`, `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`). No AWS keys are stored on the host.
- Three ECR repositories named `user-service`, `product-service` and `order-service`.
- Security group: port 22 from the Jenkins host only, and the app port (8080) from wherever clients connect.

## Releases and rollback

Each deployment writes the release to `~/app/.env` on the host (`REGISTRY`, `IMAGE_TAG`, `NGINX_PORT`) and appends it to `~/app/releases.log`. Before switching, the previous `.env` is saved as `.env.previous`. If the new containers fail their health checks, the pipeline restores the previous release and marks the build as failed.

To roll back by hand to an earlier tag, on the host:

```bash
cd ~/app
sed -i 's/^IMAGE_TAG=.*/IMAGE_TAG=<earlier-tag>/' .env
aws ecr get-login-password --region <region> \
  | docker login --username AWS --password-stdin <account>.dkr.ecr.<region>.amazonaws.com
docker compose pull
docker compose up -d --no-build --wait
```
   Webhook test - auto build check

Earlier tags are listed in `releases.log` and in the ECR repositories.


---
## My Implementation - CI/CD on AWS

### Architecture
GitHub -> Webhook -> Jenkins -> Docker Build -> ECR -> EC2
Prometheus + Node Exporter -> Grafana

### Services
- user-service - 8081
- product-service - 8082
- order-service - 8083

### Infra - Terraform
- `terraform/main.tf` - ECR x3, EC2, Security Group
- Run: `terraform init`, `terraform validate`, `terraform plan`

### Deployment
1. Push code -> Jenkins Build #17 triggered
2. Images pushed to ECR
3. Deployed to EC2: http://3.6.64.63:8081/api/users

### Monitoring
- Prometheus: http://3.6.64.63:9090
- Grafana: http://3.6.64.63:3000 - Dashboard ID 1860

### Rollback & Cleanup
- Rollback: docker run <previous-tag>
- Cleanup: docker compose down, terraform destroy
