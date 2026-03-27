# rap-infra

Infrastructure configuration for the RAP (Research Assistant Platform) project.

---

## Overview

This repository manages the shared infrastructure for the RAP project, including database schema and Docker Compose configuration for local development.

```
rap-infra/
├── docker-compose.yml   # 전체 서비스 로컬 실행 환경
├── .env.example         # 환경변수 템플릿
├── db/
│   └── schema.sql       # PostgreSQL DDL (최초 실행 시 자동 적용)
└── README.md
```

---

## Requirements

- Docker 24.0+
- Docker Compose 2.0+

---

## Getting Started

### 1. 레포지토리 클론 구조

모든 RAP 레포지토리를 같은 디렉토리 아래에 클론해야 해요.

```
~/projects/
├── rap-infra/       ← 현재 레포
├── rap-agent/
├── rap-pipeline/
├── rap-backend/
└── rap-frontend/
```

### 2. 환경변수 설정

```bash
cp .env.example .env
```

`.env` 파일을 열어 아래 값을 수정해요.

```bash
POSTGRES_DB=rap
POSTGRES_USER=rap
POSTGRES_PASSWORD=your_password_here   # 변경 필요
POSTGRES_PORT=5432
```

### 3. 실행

```bash
docker-compose up -d
```

### 4. DB 초기화 확인

컨테이너 최초 실행 시 `db/schema.sql`이 자동으로 적용돼요.

```bash
# 테이블 생성 확인
docker exec rap-db psql -U rap -d rap -c "\dt"

# 인덱스 확인
docker exec rap-db psql -U rap -d rap -c "\di"
```

정상이면 아래 테이블 3개가 보여야 해요.

```
 papers
 paper_chunks
 citation_history
```

---

## Database Schema

### papers
arXiv에서 수집한 논문 메타데이터를 저장해요.

| 컬럼 | 타입 | 설명 |
|------|------|------|
| id | UUID | 기본 키 |
| arxiv_id | VARCHAR | arXiv 고유 ID (upsert 기준) |
| title | TEXT | 논문 제목 |
| authors | JSONB | 저자 목록 |
| abstract | TEXT | 초록 |
| category | VARCHAR | arXiv 카테고리 (cs.AI, cs.LG 등) |
| topics | TEXT[] | gpt-4o-mini 추출 토픽 태그 |
| keywords | TEXT[] | gpt-4o-mini 추출 키워드 |
| citation_count | INT | 현재 인용수 |
| update_tier | VARCHAR | citation 업데이트 주기 (daily/weekly/monthly/quarterly) |
| published_at | TIMESTAMP | 논문 발행일 |

### paper_chunks
RAG를 위한 논문 청크 및 임베딩을 저장해요.

| 컬럼 | 타입 | 설명 |
|------|------|------|
| id | UUID | 기본 키 |
| paper_id | UUID | papers FK |
| chunk_index | INT | 청크 순서 |
| chunk_text | TEXT | 청킹된 본문 |
| embedding | vector(1536) | text-embedding-3-small 벡터 |

### citation_history
인용수 변화 이력을 저장해요. 트렌딩 논문 계산에 사용돼요.

| 컬럼 | 타입 | 설명 |
|------|------|------|
| id | UUID | 기본 키 |
| paper_id | UUID | papers FK |
| citation_count | INT | 해당 시점 인용수 스냅샷 |
| recorded_at | TIMESTAMP | 기록 시각 (트리거 자동 적재) |

---

## Network

모든 RAP 서비스는 `rap-network` Docker 네트워크를 공유해요.
각 서비스는 컨테이너 이름으로 통신해요.

```
rap-backend  →  rap-db     jdbc:postgresql://rap-db:5432/rap
rap-backend  →  rap-agent  http://rap-agent:8000
```

다른 서비스 docker-compose.yml에도 아래를 추가하면 같은 네트워크에 참여해요.

```yaml
networks:
  rap-network:
    name: rap-network
    driver: bridge
```

---

## Useful Commands

```bash
# 실행
docker-compose up -d

# 중지
docker-compose down

# 로그 확인
docker-compose logs -f db

# DB 접속
docker exec -it rap-db psql -U rap -d rap

# 볼륨 포함 완전 초기화 (스키마 재적용 시)
docker-compose down -v
docker-compose up -d
```

---

## Related Repositories

| 레포 | 설명 |
|------|------|
| [rap-agent](https://github.com/rap-research/rap-agent) | LangGraph 기반 AI Agent (FastAPI) |
| [rap-pipeline](https://github.com/rap-research/rap-pipeline) | arXiv 논문 수집 파이프라인 (Airflow) |
| [rap-backend](https://github.com/rap-research/rap-backend) | API 게이트웨이 (Spring Boot) |
| [rap-frontend](https://github.com/rap-research/rap-frontend) | 채팅 UI 및 논문 브라우저 (React) |
```

---