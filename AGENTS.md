### Комментарии, объяснения, пояснения и тд. все на русском.


### Сценарий для бекенда.
- стандарт PEP 8.
- Архитектура слоенная с разбиением на сервисы/репозитории/api.
- Пример архитектуры:
```text
project/
  backend/
    app/
      main.py
      api/
        router.py
        deps.py
        routes/           
                        
      core/               
      db/                
      models/             
      schemas/            
      services/           
      repositories/       
      storage/            
      scripts/           
    alembic/
      versions/
    alembic.ini
    tests/
    Dockerfile
    Dockerfile.dev
  frontend/
    src/
      app/                
      api/                # HTTP-клиент, функции запросов, типы
      pages/
      features/          
      components/
      styles/
        style.scss        # единая точка входа стилей
        blocks/           # логические SCSS-блоки
          _root.scss      # глобальные CSS-переменные в :root
    public/
    package.json
    package-lock.json
    vite.config.ts
    Dockerfile
    Dockerfile.dev
```

### Сценарий для фронтенда.
- для генерации интерфейса использовать antd.
- использовать scss вместо css. + использовать глобальные переменные из root и разбивать стили на
  логические блоки в папке blocks.
- стилистика кода фронта - Airbnb React/JSX Style Guide + 4 пробела. точки с запятой ставить.