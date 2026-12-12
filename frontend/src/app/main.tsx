import { ConfigProvider } from 'antd';
import ruRU from 'antd/locale/ru_RU';
import { createRoot } from 'react-dom/client';

const root = document.getElementById('root');

if (root) {
    createRoot(root).render(
        <ConfigProvider locale={ruRU} theme={{ token: { colorPrimary: '#1d5e66' } }}>
        </ConfigProvider>,
    );
}
