-- ──────────────────────────────────────
-- extensions
-- ──────────────────────────────────────
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS vector;

-- ──────────────────────────────────────
-- papers
-- ──────────────────────────────────────
CREATE TABLE papers (
    id                  UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    arxiv_id            VARCHAR(50) NOT NULL UNIQUE,
    title               TEXT        NOT NULL,
    authors             JSONB       NOT NULL DEFAULT '[]',
    abstract            TEXT,
    category            VARCHAR(20) NOT NULL,
    topics              TEXT[]      DEFAULT '{}',
    keywords            TEXT[]      DEFAULT '{}',
    citation_count      INT         NOT NULL DEFAULT 0,
    citation_updated_at TIMESTAMP,
    update_tier         VARCHAR(20) NOT NULL DEFAULT 'daily'
                            CHECK (update_tier IN ('daily', 'weekly', 'monthly', 'quarterly')),
    pdf_url             VARCHAR(500),
    published_at        TIMESTAMP,
    created_at          TIMESTAMP   NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMP   NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE  papers                      IS 'arXiv 논문 메타데이터';
COMMENT ON COLUMN papers.id                   IS '기본 키';
COMMENT ON COLUMN papers.arxiv_id             IS 'arXiv 고유 ID — upsert 기준';
COMMENT ON COLUMN papers.title                IS '논문 제목';
COMMENT ON COLUMN papers.authors              IS '저자 목록 (JSON 배열)';
COMMENT ON COLUMN papers.abstract             IS '논문 초록';
COMMENT ON COLUMN papers.category             IS 'arXiv 카테고리 (cs.AI, cs.LG 등)';
COMMENT ON COLUMN papers.topics               IS 'gpt-4o-mini 추출 토픽 태그 배열';
COMMENT ON COLUMN papers.keywords             IS 'gpt-4o-mini 추출 키워드 배열';
COMMENT ON COLUMN papers.citation_count       IS '현재 인용수 (Semantic Scholar 기준)';
COMMENT ON COLUMN papers.citation_updated_at  IS '인용수 마지막 업데이트 시각';
COMMENT ON COLUMN papers.update_tier          IS 'citation 업데이트 주기 — daily(1주 이내) / weekly(1개월) / monthly(6개월) / quarterly(6개월+)';
COMMENT ON COLUMN papers.pdf_url              IS 'arXiv PDF 다운로드 URL';
COMMENT ON COLUMN papers.published_at         IS '논문 최초 발행일';
COMMENT ON COLUMN papers.created_at           IS '레코드 생성일';
COMMENT ON COLUMN papers.updated_at           IS '레코드 수정일 — 트리거로 자동 갱신';

-- ──────────────────────────────────────
-- paper_chunks
-- ──────────────────────────────────────
CREATE TABLE paper_chunks (
    id          UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    paper_id    UUID        NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
    chunk_index INT         NOT NULL,
    chunk_text  TEXT        NOT NULL,
    embedding   vector(1536),
    created_at  TIMESTAMP   NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE  paper_chunks             IS 'RAG용 논문 청크 및 임베딩';
COMMENT ON COLUMN paper_chunks.id          IS '기본 키';
COMMENT ON COLUMN paper_chunks.paper_id    IS 'papers FK — 논문 삭제 시 CASCADE 삭제';
COMMENT ON COLUMN paper_chunks.chunk_index IS '청크 순서 (0부터 시작)';
COMMENT ON COLUMN paper_chunks.chunk_text  IS '청킹된 본문 텍스트';
COMMENT ON COLUMN paper_chunks.embedding   IS 'text-embedding-3-small 1536차원 벡터 (pgvector)';
COMMENT ON COLUMN paper_chunks.created_at  IS '레코드 생성일';

-- ──────────────────────────────────────
-- citation_history
-- ──────────────────────────────────────
CREATE TABLE citation_history (
    id              UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    paper_id        UUID        NOT NULL REFERENCES papers(id) ON DELETE CASCADE,
    citation_count  INT         NOT NULL,
    recorded_at     TIMESTAMP   NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE  citation_history                IS '인용수 변화 이력 — 트렌딩 계산 기반';
COMMENT ON COLUMN citation_history.id             IS '기본 키';
COMMENT ON COLUMN citation_history.paper_id       IS 'papers FK — 논문 삭제 시 CASCADE 삭제';
COMMENT ON COLUMN citation_history.citation_count IS '해당 시점 인용수 스냅샷';
COMMENT ON COLUMN citation_history.recorded_at    IS '인용수 기록 시각';

-- ──────────────────────────────────────
-- indexes
-- ──────────────────────────────────────

-- 논문 조회
CREATE INDEX idx_papers_category        ON papers (category);
CREATE INDEX idx_papers_published_at    ON papers (published_at DESC);
CREATE INDEX idx_papers_update_tier     ON papers (update_tier);
CREATE INDEX idx_papers_citation_count  ON papers (citation_count DESC);

-- 카테고리 + 날짜 복합 (Airflow 증분 수집 쿼리 최적화)
CREATE INDEX idx_papers_category_published
    ON papers (category, published_at DESC);

-- 토픽 / 키워드 검색 (GIN)
CREATE INDEX idx_papers_topics    ON papers USING GIN (topics);
CREATE INDEX idx_papers_keywords  ON papers USING GIN (keywords);

-- 청크 조회
CREATE INDEX idx_chunks_paper_id    ON paper_chunks (paper_id);
CREATE INDEX idx_chunks_paper_order ON paper_chunks (paper_id, chunk_index);

-- pgvector 유사도 검색 (HNSW — IVFFlat보다 검색 성능 우수)
CREATE INDEX idx_chunks_embedding ON paper_chunks
    USING hnsw (embedding vector_cosine_ops);

-- citation_history 조회
CREATE INDEX idx_citation_paper_id    ON citation_history (paper_id);
CREATE INDEX idx_citation_recorded_at ON citation_history (recorded_at DESC);

-- 트렌딩 계산용 복합 인덱스 (paper_id + recorded_at)
CREATE INDEX idx_citation_paper_date
    ON citation_history (paper_id, recorded_at DESC);

-- ──────────────────────────────────────
-- trigger — updated_at 자동 갱신
-- ──────────────────────────────────────
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_papers_updated_at
    BEFORE UPDATE ON papers
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- ──────────────────────────────────────
-- trigger — citation_count 변경 시 자동 이력 적재
-- ──────────────────────────────────────
CREATE OR REPLACE FUNCTION record_citation_history()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.citation_count IS DISTINCT FROM OLD.citation_count THEN
        INSERT INTO citation_history (paper_id, citation_count)
        VALUES (NEW.id, NEW.citation_count);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_citation_history
    AFTER UPDATE OF citation_count ON papers
    FOR EACH ROW EXECUTE FUNCTION record_citation_history();

-- ──────────────────────────────────────
-- view — 트렌딩 논문 (최근 7일 citation 증가량)
-- ──────────────────────────────────────
CREATE OR REPLACE VIEW v_trending_papers AS
SELECT
    p.id,
    p.arxiv_id,
    p.title,
    p.category,
    p.topics,
    p.citation_count,
    p.published_at,
    (p.citation_count - COALESCE(
        (SELECT ch.citation_count
         FROM citation_history ch
         WHERE ch.paper_id = p.id
           AND ch.recorded_at <= NOW() - INTERVAL '7 days'
         ORDER BY ch.recorded_at DESC
         LIMIT 1), 0
    )) AS citation_increase_7d
FROM papers p
ORDER BY citation_increase_7d DESC;

COMMENT ON VIEW v_trending_papers IS '최근 7일 citation 증가량 기준 트렌딩 논문 — get_trending_papers Tool 사용';