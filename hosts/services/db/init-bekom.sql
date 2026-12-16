REVOKE ALL ON SCHEMA public FROM PUBLIC;

CREATE TABLE IF NOT EXISTS public.service_records (
    id SERIAL PRIMARY KEY,
    code VARCHAR(32) NOT NULL UNIQUE,
    title VARCHAR(128) NOT NULL,
    classification VARCHAR(32) NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.service_records (code, title, classification)
VALUES
    ('BEKOM-REC-01', 'Rejestr konfiguracji nowego biura', 'INTERNAL'),
    ('BEKOM-REC-02', 'Raport zgodnosci segmentacji sieci', 'CONFIDENTIAL'),
    ('BEKOM-REC-03', 'Harmonogram okien serwisowych SOC', 'INTERNAL')
ON CONFLICT (code) DO NOTHING;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;
