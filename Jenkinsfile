// CI/CD pipeline: Checkout -> Validate -> Build -> Tag -> Test -> Push to ECR -> Deploy to EC2 -> Verify
//
// Agent requirements: Docker with the Compose plugin, AWS CLI v2, curl, ssh/scp.
// Jenkins plugins: Pipeline, Git, GitHub (webhook trigger), SSH Agent.
// AWS access on the agent: an IAM instance role (preferred) or AWS CLI credentials
// allowed to push to the three ECR repositories.

pipeline {
    agent any

    triggers {
        githubPush()
    }

    options {
        timestamps()
        disableConcurrentBuilds()
        timeout(time: 30, unit: 'MINUTES')
        buildDiscarder(logRotator(numToKeepStr: '20'))
    }

    environment {
        // Deployment settings: edit these values for your AWS account and EC2 host
        AWS_REGION         = 'ap-south-1'          // AWS region of the ECR repositories
        AWS_ACCOUNT_ID     = '337058059357'                    // AWS account ID that owns the ECR repositories
        EC2_HOST           = '15.252.107.88'                    // Public IP or DNS name of the EC2 host
        EC2_USER           = 'ubuntu'              // SSH user on the EC2 host
        SSH_CREDENTIALS_ID = 'ec2-ssh-key'         // Jenkins credential ID (SSH private key) for the EC2 host
        APP_PORT           = '8080'                // Host port Nginx is published on
        DEPLOY_BRANCH      = 'main'                // Only this branch is pushed and deployed

        SERVICES     = 'user-service product-service order-service'
        REMOTE_DIR   = "/home/${EC2_USER}/app"
        COMPOSE_TEST = "ci-${env.BUILD_NUMBER}"
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
                script {
                    env.GIT_SHORT = sh(script: 'git rev-parse --short=7 HEAD', returnStdout: true).trim()
                    env.IMAGE_TAG = "${env.BUILD_NUMBER}-${env.GIT_SHORT}"
                    // Without an account ID (e.g. pull-request builds) images keep local names only
                    if (env.AWS_ACCOUNT_ID?.trim()) {
                        env.REGISTRY_HOST = "${env.AWS_ACCOUNT_ID.trim()}.dkr.ecr.${env.AWS_REGION}.amazonaws.com"
                        env.REGISTRY = "${env.REGISTRY_HOST}/"
                    } else {
                        env.REGISTRY_HOST = ''
                        env.REGISTRY = ''
                    }
                    // Plain pipeline jobs have no BRANCH_NAME; treat them as the deploy branch.
                    env.IS_DEPLOY_BRANCH = (env.BRANCH_NAME == null || env.BRANCH_NAME == env.DEPLOY_BRANCH).toString()
                    currentBuild.displayName = "#${env.BUILD_NUMBER} ${env.IMAGE_TAG}"
                }
                echo "Image tag: ${env.IMAGE_TAG}  Deploy branch: ${env.IS_DEPLOY_BRANCH}"
            }
        }

        stage('Validate') {
            steps {
                script {
                    if (env.IS_DEPLOY_BRANCH == 'true') {
                        if (!env.AWS_ACCOUNT_ID?.trim()) { error 'AWS_ACCOUNT_ID variable is empty' }
                        if (!env.EC2_HOST?.trim())       { error 'EC2_HOST variable is empty' }
                    }
                }
                sh '''
                    set -eu
                    docker compose config --quiet
                    for svc in $SERVICES; do
                        test -f "services/$svc/Dockerfile"
                        test -f "services/$svc/package-lock.json"
                        # Syntax-check the service code without needing Node on the agent
                        docker run --rm -v "$PWD/services/$svc:/app:ro" -w /app node:24-alpine node --check src/index.js
                    done
                '''
            }
        }

        stage('Build') {
            steps {
                sh '''
                    set -eu
                    for svc in $SERVICES; do
                        docker build --pull -t "$svc:$IMAGE_TAG" "services/$svc"
                    done
                '''
            }
        }

        stage('Tag') {
            steps {
                sh '''
                    set -eu
                    for svc in $SERVICES; do
                        docker tag "$svc:$IMAGE_TAG" "${REGISTRY}$svc:$IMAGE_TAG"
                        docker tag "$svc:$IMAGE_TAG" "${REGISTRY}$svc:latest"
                    done
                '''
            }
        }

        stage('Test') {
            environment {
                NGINX_PORT = '0'   // random free host port, so parallel jobs never clash
            }
            steps {
                sh '''
                    set -eu
                    docker compose -p "$COMPOSE_TEST" up -d --no-build --wait
                    for path in users products orders; do
                        echo "GET /api/$path"
                        docker compose -p "$COMPOSE_TEST" exec -T nginx wget -q -O - "http://127.0.0.1/api/$path"
                        echo
                    done
                    # Unknown paths must return 404
                    if docker compose -p "$COMPOSE_TEST" exec -T nginx wget -q -O /dev/null http://127.0.0.1/unknown; then
                        echo "Expected 404 for /unknown" >&2
                        exit 1
                    fi
                '''
            }
            post {
                always {
                    sh 'docker compose -p "$COMPOSE_TEST" down -v --remove-orphans || true'
                }
            }
        }

        stage('Push to ECR') {
            when { expression { env.IS_DEPLOY_BRANCH == 'true' } }
            steps {
                sh '''
                    set -eu
                    aws ecr get-login-password --region "$AWS_REGION" \
                        | docker login --username AWS --password-stdin "$REGISTRY_HOST"
                    for svc in $SERVICES; do
                        docker push "${REGISTRY}$svc:$IMAGE_TAG"
                        docker push "${REGISTRY}$svc:latest"
                    done
                '''
            }
        }

        stage('Deploy to EC2') {
            when { expression { env.IS_DEPLOY_BRANCH == 'true' } }
            steps {
                sshagent(credentials: [env.SSH_CREDENTIALS_ID]) {
                    sh '''
                        set -eu
                        SSH_OPTS="-o StrictHostKeyChecking=accept-new -o ConnectTimeout=15"
                        TARGET="$EC2_USER@$EC2_HOST"

                        ssh $SSH_OPTS "$TARGET" "mkdir -p $REMOTE_DIR/nginx"
                        scp $SSH_OPTS docker-compose.yml "$TARGET:$REMOTE_DIR/docker-compose.yml"
                        scp $SSH_OPTS nginx/default.conf "$TARGET:$REMOTE_DIR/nginx/default.conf"

                        # The EC2 host pulls from ECR with its IAM instance role; no keys are copied.
                        ssh $SSH_OPTS "$TARGET" \
                            "REMOTE_DIR=$REMOTE_DIR AWS_REGION=$AWS_REGION REGISTRY_HOST=$REGISTRY_HOST REGISTRY=$REGISTRY IMAGE_TAG=$IMAGE_TAG APP_PORT=$APP_PORT bash -s" <<'REMOTE'
set -eu
cd "$REMOTE_DIR"

aws ecr get-login-password --region "$AWS_REGION" \
    | docker login --username AWS --password-stdin "$REGISTRY_HOST"

# Keep the running release so it can be restored if this one fails
[ -f .env ] && cp .env .env.previous

cat > .env <<EOF
REGISTRY=$REGISTRY
IMAGE_TAG=$IMAGE_TAG
NGINX_PORT=$APP_PORT
EOF

docker compose pull
if ! docker compose up -d --no-build --wait --remove-orphans; then
    echo "Release $IMAGE_TAG failed health checks" >&2
    if [ -f .env.previous ]; then
        echo "Rolling back to the previous release" >&2
        cp .env.previous .env
        docker compose up -d --no-build --wait --remove-orphans || true
    fi
    exit 1
fi

docker image prune -f
echo "$IMAGE_TAG deployed at $(date -u +%FT%TZ)" >> releases.log
REMOTE
                    '''
                }
            }
        }

        stage('Verify') {
            when { expression { env.IS_DEPLOY_BRANCH == 'true' } }
            steps {
                sh '''
                    set -eu
                    for path in users products orders; do
                        echo "GET http://$EC2_HOST:$APP_PORT/api/$path"
                        curl -fsS --retry 5 --retry-delay 3 --retry-all-errors --max-time 10 \
                            "http://$EC2_HOST:$APP_PORT/api/$path"
                        echo
                    done
                '''
            }
        }
    }

    post {
        success {
            echo "Pipeline succeeded for ${env.IMAGE_TAG}"
        }
        failure {
            echo "Pipeline failed for ${env.IMAGE_TAG}; check the stage logs above"
        }
        always {
            sh '''
                for svc in $SERVICES; do
                    docker image rm -f "$svc:${IMAGE_TAG:-none}" "${REGISTRY:-}$svc:${IMAGE_TAG:-none}" >/dev/null 2>&1 || true
                done
                docker image prune -f >/dev/null 2>&1 || true
            '''
        }
    }
}
