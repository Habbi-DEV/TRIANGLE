import { useEffect, lazy, Suspense } from 'react';
import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom';
import { ThemeProvider } from './contexts/ThemeContext';
import { LanguageProvider } from './lib/i18n';
const ProtectedRoute = lazy(() => import('./components/ProtectedRoute'));
const RoleGuard = lazy(() => import('./components/RoleGuard'));
import { ToastProvider } from './components/ui/ToastProvider';
import MenuPage from './pages/MenuPage';
const LoginPage = lazy(() => import('./pages/LoginPage'));
const AdminLayout = lazy(() => import('./pages/admin/AdminLayout'));
const DashboardPage = lazy(() => import('./pages/admin/DashboardPage'));
const RegisterPage = lazy(() => import('./pages/admin/RegisterPage'));
const OrdersPage = lazy(() => import('./pages/admin/OrdersPage'));
const MenuManagePage = lazy(() => import('./pages/admin/MenuManagePage'));
const TablesPage = lazy(() => import('./pages/admin/TablesPage'));
const InventoryPage = lazy(() => import('./pages/admin/InventoryPage'));
const SchemaPage = lazy(() => import('./pages/admin/SchemaPage'));
const SettingsPage = lazy(() => import('./pages/admin/SettingsPage'));
const StaffPage = lazy(() => import('./pages/admin/StaffPage'));
const DriverLayout = lazy(() => import('./pages/driver/DriverLayout'));
const DriverActivePage = lazy(() => import('./pages/driver/DriverActivePage'));
const DriverAvailablePage = lazy(() => import('./pages/driver/DriverAvailablePage'));
const DriverHistoryPage = lazy(() => import('./pages/driver/DriverHistoryPage'));
import { loadSettings } from './lib/settings';
import UpdatePrompt from './components/UpdatePrompt';
import BrandApplier from './components/BrandApplier';
const StaffAuthLayout = lazy(() => import('./components/StaffAuthLayout'));
const QaConnectionCheck = lazy(() => import('./pages/QaConnectionCheck'));

export default function App() {
  // Loaded once at the root so money() (used on both the public e-menu and
  // the admin dashboard) has the real currency as early as possible. Until
  // this resolves, money() falls back to EUR. Also syncs the browser tab
  // title to the configured restaurant name, so a rename in Settings shows
  // up there too, not just in the header/sidebar.
  useEffect(() => {
    loadSettings().then((s) => {
      if (s?.restaurant_name) document.title = s.restaurant_name;
    });
  }, []);

  return (
    <ThemeProvider>
    <LanguageProvider>
    <ToastProvider>
      <UpdatePrompt />
      <BrandApplier />
      <BrowserRouter>
        <Suspense fallback={<div className="p-6 text-center">Chargement…</div>}>
        <Routes>
          {/* Temporary read-only browser-to-QA database diagnostic. */}
          <Route path="/__qa-check" element={<QaConnectionCheck />} />
          {/* Customer-facing e-menu stays outside the staff auth bundle. */}
          <Route path="/" element={<MenuPage />} />
          <Route element={<StaffAuthLayout />}>
          <Route path="/login" element={<LoginPage />} />

          {/* Staff dashboard — one shell (/admin), nav + routes filtered by role.
              Each child is additionally guarded so a direct URL can't bypass the nav filter. */}
          <Route
            path="/admin"
            element={
              <ProtectedRoute allowedRoles={['admin', 'cashier', 'kitchen']}>
                <AdminLayout />
              </ProtectedRoute>
            }
          >
            <Route index element={<RoleGuard allowedRoles={['admin', 'cashier', 'kitchen']}><DashboardPage /></RoleGuard>} />
            <Route path="register" element={<RoleGuard allowedRoles={['admin', 'cashier']}><RegisterPage /></RoleGuard>} />
            <Route path="orders" element={<RoleGuard allowedRoles={['admin', 'cashier', 'kitchen']}><OrdersPage /></RoleGuard>} />
            <Route path="menu" element={<RoleGuard allowedRoles={['admin']}><MenuManagePage /></RoleGuard>} />
            <Route path="tables" element={<RoleGuard allowedRoles={['admin', 'cashier']}><TablesPage /></RoleGuard>} />
            <Route path="inventory" element={<RoleGuard allowedRoles={['admin', 'kitchen']}><InventoryPage /></RoleGuard>} />
            <Route path="schema" element={<RoleGuard allowedRoles={['admin']}><SchemaPage /></RoleGuard>} />
            <Route path="settings" element={<RoleGuard allowedRoles={['admin']}><SettingsPage /></RoleGuard>} />
            <Route path="staff" element={<RoleGuard allowedRoles={['admin']}><StaffPage /></RoleGuard>} />
          </Route>

          {/* Delivery Driver Dashboard — mobile-first, separate shell from /admin */}
          <Route
            path="/driver"
            element={
              <ProtectedRoute allowedRoles={['delivery_driver']}>
                <DriverLayout />
              </ProtectedRoute>
            }
          >
            <Route index element={<DriverActivePage />} />
            <Route path="available" element={<DriverAvailablePage />} />
            <Route path="history" element={<DriverHistoryPage />} />
          </Route>

          </Route>
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
        </Suspense>
      </BrowserRouter>
    </ToastProvider>
    </LanguageProvider>
    </ThemeProvider>
  );
}
