#!/bin/bash

p1() {
bash <<'__KRUZZY_1__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Services/Servers/ServerDeletionService.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Delete Server..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Services\Servers;

use Illuminate\Support\Facades\Auth;
use Pterodactyl\Exceptions\DisplayException;
use Illuminate\Http\Response;
use Pterodactyl\Models\Server;
use Illuminate\Support\Facades\Log;
use Illuminate\Database\ConnectionInterface;
use Pterodactyl\Repositories\Wings\DaemonServerRepository;
use Pterodactyl\Services\Databases\DatabaseManagementService;
use Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException;

class ServerDeletionService
{
    protected bool $force = false;

    /**
     * ServerDeletionService constructor.
     */
    public function __construct(
        private ConnectionInterface $connection,
        private DaemonServerRepository $daemonServerRepository,
        private DatabaseManagementService $databaseManagementService
    ) {
    }

    /**
     * Set if the server should be forcibly deleted from the panel (ignoring daemon errors) or not.
     */
    public function withForce(bool $bool = true): self
    {
        $this->force = $bool;
        return $this;
    }

    /**
     * Delete a server from the panel and remove any associated databases from hosts.
     *
     * @throws \Throwable
     * @throws \Pterodactyl\Exceptions\DisplayException
     */
    public function handle(Server $server): void
    {
        $user = Auth::user();

        // 🔒 Proteksi: hanya Admin ID = 1 boleh menghapus server siapa saja.
        // Selain itu, user biasa hanya boleh menghapus server MILIKNYA SENDIRI.
        // Jika tidak ada informasi pemilik dan pengguna bukan admin, tolak.
        if ($user) {
            if ($user->id !== 1) {
                // Coba deteksi owner dengan beberapa fallback yang umum.
                $ownerId = $server->owner_id
                    ?? $server->user_id
                    ?? ($server->owner?->id ?? null)
                    ?? ($server->user?->id ?? null);

                if ($ownerId === null) {
                    // Tidak jelas siapa pemiliknya — jangan izinkan pengguna biasa menghapus.
                    throw new DisplayException('Akses ditolak: informasi pemilik server tidak tersedia.');
                }

                if ($ownerId !== $user->id) {
                    throw new DisplayException('❌Akses ditolak: Anda hanya dapat menghapus server milik Anda sendiri');
                }
            }
            // jika $user->id === 1, lanjutkan (admin super)
        }
        // Jika tidak ada $user (mis. CLI/background job), biarkan proses berjalan.

        try {
            $this->daemonServerRepository->setServer($server)->delete();
        } catch (DaemonConnectionException $exception) {
            // Abaikan error 404, tapi lempar error lain jika tidak mode force
            if (!$this->force && $exception->getStatusCode() !== Response::HTTP_NOT_FOUND) {
                throw $exception;
            }

            Log::warning($exception);
        }

        $this->connection->transaction(function () use ($server) {
            foreach ($server->databases as $database) {
                try {
                    $this->databaseManagementService->delete($database);
                } catch (\Exception $exception) {
                    if (!$this->force) {
                        throw $exception;
                    }

                    // Jika gagal delete database di host, tetap hapus dari panel
                    $database->delete();
                    Log::warning($exception);
                }
            }

            $server->delete();
        });
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Delete Server berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa hapus server lain."
__KRUZZY_1__
}

p2() {
bash <<'__KRUZZY_2__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/UserController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi UserController.php anti hapus dan anti ubah data user..."

# Backup file lama jika ada
if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" <<'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin;

use Illuminate\View\View;
use Illuminate\Http\Request;
use Pterodactyl\Models\User;
use Pterodactyl\Models\Model;
use Illuminate\Support\Collection;
use Illuminate\Http\RedirectResponse;
use Prologue\Alerts\AlertsMessageBag;
use Spatie\QueryBuilder\QueryBuilder;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Exceptions\DisplayException;
use Pterodactyl\Http\Controllers\Controller;
use Illuminate\Contracts\Translation\Translator;
use Pterodactyl\Services\Users\UserUpdateService;
use Pterodactyl\Traits\Helpers\AvailableLanguages;
use Pterodactyl\Services\Users\UserCreationService;
use Pterodactyl\Services\Users\UserDeletionService;
use Pterodactyl\Http\Requests\Admin\UserFormRequest;
use Pterodactyl\Http\Requests\Admin\NewUserFormRequest;
use Pterodactyl\Contracts\Repository\UserRepositoryInterface;
class UserController extends Controller
{
    use AvailableLanguages;

    /**
     * UserController constructor.
     */
    public function __construct(
        protected AlertsMessageBag $alert,
        protected UserCreationService $creationService,
        protected UserDeletionService $deletionService,
        protected Translator $translator,
        protected UserUpdateService $updateService,
        protected UserRepositoryInterface $repository,
        protected ViewFactory $view
    ) {
    }

    /**
     * Display user index page.
     */
    public function index(Request $request): View
    {
        $users = QueryBuilder::for(
            User::query()->select('users.*')
                ->selectRaw('COUNT(DISTINCT(subusers.id)) as subuser_of_count')
                ->selectRaw('COUNT(DISTINCT(servers.id)) as servers_count')
                ->leftJoin('subusers', 'subusers.user_id', '=', 'users.id')
                ->leftJoin('servers', 'servers.owner_id', '=', 'users.id')
                ->groupBy('users.id')
        )
            ->allowedFilters(['username', 'email', 'uuid'])
            ->allowedSorts(['id', 'uuid'])
            ->paginate(50);

        return $this->view->make('admin.users.index', ['users' => $users]);
    }

    /**
     * Display new user page.
     */
    public function create(): View
    {
        return $this->view->make('admin.users.new', [
            'languages' => $this->getAvailableLanguages(true),
        ]);
    }

    /**
     * Display user view page.
     */
    public function view(User $user): View
    {
        return $this->view->make('admin.users.view', [
            'user' => $user,
            'languages' => $this->getAvailableLanguages(true),
        ]);
    }

    /**
     * Delete a user from the system.
     *
     * @throws Exception
     * @throws PterodactylExceptionsDisplayException
     */
    public function delete(Request $request, User $user): RedirectResponse
    {
        // === FITUR TAMBAHAN: Proteksi hapus user ===
        if ($request->user()->id !== 1) {
            throw new DisplayException("❌ Hanya admin ID 1 yang dapat menghapus user lain!");
        }
        // ============================================

        if ($request->user()->id === $user->id) {
            throw new DisplayException($this->translator->get('admin/user.exceptions.user_has_servers'));
        }

        $this->deletionService->handle($user);

        return redirect()->route('admin.users');
    }

    /**
     * Create a user.
     *
     * @throws Exception
     * @throws Throwable
     */
    public function store(NewUserFormRequest $request): RedirectResponse
    {
        $user = $this->creationService->handle($request->normalize());
        $this->alert->success($this->translator->get('admin/user.notices.account_created'))->flash();

        return redirect()->route('admin.users.view', $user->id);
    }

    /**
     * Update a user on the system.
     *
     * @throws PterodactylExceptionsModelDataValidationException
     * @throws PterodactylExceptionsRepositoryRecordNotFoundException
     */
    public function update(UserFormRequest $request, User $user): RedirectResponse
    {
        // === FITUR TAMBAHAN: Proteksi ubah data penting ===
        $restrictedFields = ['email', 'first_name', 'last_name', 'password'];

        foreach ($restrictedFields as $field) {
            if ($request->filled($field) && $request->user()->id !== 1) {
                throw new DisplayException("⚠️ Data hanya bisa diubah oleh admin ID 1.");
            }
        }

        // Cegah turunkan level admin ke user biasa
        if ($user->root_admin && $request->user()->id !== 1) {
            throw new DisplayException("🚫 Tidak dapat menurunkan hak admin pengguna ini. Hanya ID 1 yang memiliki izin.");
        }
        // ====================================================

        $this->updateService
            ->setUserLevel(User::USER_LEVEL_ADMIN)
            ->handle($user, $request->normalize());

        $this->alert->success(trans('admin/user.notices.account_updated'))->flash();

        return redirect()->route('admin.users.view', $user->id);
    }

    /**
     * Get a JSON response of users on the system.
     */
    public function json(Request $request): Model|Collection
    {
        $users = QueryBuilder::for(User::query())->allowedFilters(['email'])->paginate(25);

        // Handle single user requests.
        if ($request->query('user_id')) {
            $user = User::query()->findOrFail($request->input('user_id'));
            $user->md5 = md5(strtolower($user->email));

            return $user;
        }

        return $users->map(function ($item) {
            $item->md5 = md5(strtolower($item->email));

            return $item;
        });
    }
}
EOF

chmod 644 "$REMOTE_PATH"
echo "✅ Proteksi UserController.php berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH"
__KRUZZY_2__
}

p3() {
bash <<'__KRUZZY_3__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/LocationController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Akses Location..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin;

use Illuminate\View\View;
use Illuminate\Http\RedirectResponse;
use Illuminate\Support\Facades\Auth;
use Pterodactyl\Models\Location;
use Prologue\Alerts\AlertsMessageBag;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Exceptions\DisplayException;
use Pterodactyl\Http\Controllers\Controller;
use Pterodactyl\Http\Requests\Admin\LocationFormRequest;
use Pterodactyl\Services\Locations\LocationUpdateService;
use Pterodactyl\Services\Locations\LocationCreationService;
use Pterodactyl\Services\Locations\LocationDeletionService;
use Pterodactyl\Contracts\Repository\LocationRepositoryInterface;

class LocationController extends Controller
{
    /**
     * LocationController constructor.
     */
    public function __construct(
        protected AlertsMessageBag $alert,
        protected LocationCreationService $creationService,
        protected LocationDeletionService $deletionService,
        protected LocationRepositoryInterface $repository,
        protected LocationUpdateService $updateService,
        protected ViewFactory $view
    ) {
    }

    /**
     * Return the location overview page.
     */
    public function index(): View
    {
        // 🔒 Cegah akses selain admin ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'Akses ditolak');
        }

        return $this->view->make('admin.locations.index', [
            'locations' => $this->repository->getAllWithDetails(),
        ]);
    }

    /**
     * Return the location view page.
     *
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function view(int $id): View
    {
        // 🔒 Cegah akses selain admin ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        return $this->view->make('admin.locations.view', [
            'location' => $this->repository->getWithNodes($id),
        ]);
    }

    /**
     * Handle request to create new location.
     *
     * @throws \Throwable
     */
    public function create(LocationFormRequest $request): RedirectResponse
    {
        // 🔒 Cegah akses selain admin ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        $location = $this->creationService->handle($request->normalize());
        $this->alert->success('Location was created successfully.')->flash();

        return redirect()->route('admin.locations.view', $location->id);
    }

    /**
     * Handle request to update or delete location.
     *
     * @throws \Throwable
     */
    public function update(LocationFormRequest $request, Location $location): RedirectResponse
    {
        // 🔒 Cegah akses selain admin ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        if ($request->input('action') === 'delete') {
            return $this->delete($location);
        }

        $this->updateService->handle($location->id, $request->normalize());
        $this->alert->success('Location was updated successfully.')->flash();

        return redirect()->route('admin.locations.view', $location->id);
    }

    /**
     * Delete a location from the system.
     *
     * @throws \Exception
     * @throws \Pterodactyl\Exceptions\DisplayException
     */
    public function delete(Location $location): RedirectResponse
    {
        // 🔒 Cegah akses selain admin ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        try {
            $this->deletionService->handle($location->id);
            return redirect()->route('admin.locations');
        } catch (DisplayException $ex) {
            $this->alert->danger($ex->getMessage())->flash();
        }

        return redirect()->route('admin.locations.view', $location->id);
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Akses Location berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa hapus server lain."
__KRUZZY_3__
}

p4() {
bash <<'__KRUZZY_4__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Nodes/NodeController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Akses Nodes..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin\Nodes;

use Illuminate\View\View;
use Illuminate\Http\Request;
use Pterodactyl\Models\Node;
use Spatie\QueryBuilder\QueryBuilder;
use Pterodactyl\Http\Controllers\Controller;
use Illuminate\Contracts\View\Factory as ViewFactory;
use Illuminate\Support\Facades\Auth; // ✅ tambahan untuk ambil user login

class NodeController extends Controller
{
    /**
     * NodeController constructor.
     */
    public function __construct(private ViewFactory $view)
    {
    }

    /**
     * Returns a listing of nodes on the system.
     */
    public function index(Request $request): View
    {
        // === 🔒 FITUR TAMBAHAN: Anti akses selain admin ID 1 ===
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, '🚫 Akses ditolak! Hanya admin ID 1 yang dapat membuka menu Nodes.');
        }
        // ======================================================

        $nodes = QueryBuilder::for(
            Node::query()->with('location')->withCount('servers')
        )
            ->allowedFilters(['uuid', 'name'])
            ->allowedSorts(['id'])
            ->paginate(25);

        return $this->view->make('admin.nodes.index', ['nodes' => $nodes]);
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Akses Nodes berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa Akses Nodes."
__KRUZZY_4__
}

p5() {
bash <<'__KRUZZY_5__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Nests/NestController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Akses Nest..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin\Nests;

use Illuminate\View\View;
use Illuminate\Http\RedirectResponse;
use Prologue\Alerts\AlertsMessageBag;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Http\Controllers\Controller;
use Pterodactyl\Services\Nests\NestUpdateService;
use Pterodactyl\Services\Nests\NestCreationService;
use Pterodactyl\Services\Nests\NestDeletionService;
use Pterodactyl\Contracts\Repository\NestRepositoryInterface;
use Pterodactyl\Http\Requests\Admin\Nest\StoreNestFormRequest;
use Illuminate\Support\Facades\Auth; // ✅ Tambahan

class NestController extends Controller
{
    /**
     * NestController constructor.
     */
    public function __construct(
        protected AlertsMessageBag $alert,
        protected NestCreationService $nestCreationService,
        protected NestDeletionService $nestDeletionService,
        protected NestRepositoryInterface $repository,
        protected NestUpdateService $nestUpdateService,
        protected ViewFactory $view
    ) {
    }

    /**
     * Render nest listing page.
     *
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function index(): View
    {
        // 🔒 Proteksi: hanya user ID 1 (superadmin) yang bisa akses menu Nest
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, '🚫 Akses ditolak! Hanya admin utama (ID 1) yang bisa membuka menu Nests.');
        }

        return $this->view->make('admin.nests.index', [
            'nests' => $this->repository->getWithCounts(),
        ]);
    }

    /**
     * Render nest creation page.
     */
    public function create(): View
    {
        return $this->view->make('admin.nests.new');
    }

    /**
     * Handle the storage of a new nest.
     *
     * @throws \Pterodactyl\Exceptions\Model\DataValidationException
     */
    public function store(StoreNestFormRequest $request): RedirectResponse
    {
        $nest = $this->nestCreationService->handle($request->normalize());
        $this->alert->success(trans('admin/nests.notices.created', ['name' => htmlspecialchars($nest->name)]))->flash();

        return redirect()->route('admin.nests.view', $nest->id);
    }

    /**
     * Return details about a nest including all the eggs and servers per egg.
     *
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function view(int $nest): View
    {
        return $this->view->make('admin.nests.view', [
            'nest' => $this->repository->getWithEggServers($nest),
        ]);
    }

    /**
     * Handle request to update a nest.
     *
     * @throws \Pterodactyl\Exceptions\Model\DataValidationException
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function update(StoreNestFormRequest $request, int $nest): RedirectResponse
    {
        $this->nestUpdateService->handle($nest, $request->normalize());
        $this->alert->success(trans('admin/nests.notices.updated'))->flash();

        return redirect()->route('admin.nests.view', $nest);
    }

    /**
     * Handle request to delete a nest.
     *
     * @throws \Pterodactyl\Exceptions\Service\HasActiveServersException
     */
    public function destroy(int $nest): RedirectResponse
    {
        $this->nestDeletionService->handle($nest);
        $this->alert->success(trans('admin/nests.notices.deleted'))->flash();

        return redirect()->route('admin.nests');
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Akses Nest berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa Akses Nest."
__KRUZZY_5__
}

p6() {
bash <<'__KRUZZY_6__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Settings/IndexController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Akses Settings..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin\Settings;

use Illuminate\View\View;
use Illuminate\Http\RedirectResponse;
use Illuminate\Support\Facades\Auth;
use Prologue\Alerts\AlertsMessageBag;
use Illuminate\Contracts\Console\Kernel;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Http\Controllers\Controller;
use Pterodactyl\Traits\Helpers\AvailableLanguages;
use Pterodactyl\Services\Helpers\SoftwareVersionService;
use Pterodactyl\Contracts\Repository\SettingsRepositoryInterface;
use Pterodactyl\Http\Requests\Admin\Settings\BaseSettingsFormRequest;

class IndexController extends Controller
{
    use AvailableLanguages;

    /**
     * IndexController constructor.
     */
    public function __construct(
        private AlertsMessageBag $alert,
        private Kernel $kernel,
        private SettingsRepositoryInterface $settings,
        private SoftwareVersionService $versionService,
        private ViewFactory $view
    ) {
    }

    /**
     * Render the UI for basic Panel settings.
     */
    public function index(): View
    {
        // 🔒 Anti akses menu Settings selain user ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        return $this->view->make('admin.settings.index', [
            'version' => $this->versionService,
            'languages' => $this->getAvailableLanguages(true),
        ]);
    }

    /**
     * Handle settings update.
     *
     * @throws \Pterodactyl\Exceptions\Model\DataValidationException
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function update(BaseSettingsFormRequest $request): RedirectResponse
    {
        // 🔒 Anti akses update settings selain user ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'BOCAH TOLOL NGINTIP NGINTIP ');
        }

        foreach ($request->normalize() as $key => $value) {
            $this->settings->set('settings::' . $key, $value);
        }

        $this->kernel->call('queue:restart');
        $this->alert->success(
            'Panel settings have been updated successfully and the queue worker was restarted to apply these changes.'
        )->flash();

        return redirect()->route('admin.settings');
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Akses Settings berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa Akses Settings."
__KRUZZY_6__
}

p7() {
bash <<'__KRUZZY_7__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Api/Client/Servers/FileController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Akses Server File Controller..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Api\Client\Servers;

use Carbon\CarbonImmutable;
use Illuminate\Http\Response;
use Illuminate\Http\JsonResponse;
use Pterodactyl\Models\Server;
use Pterodactyl\Facades\Activity;
use Pterodactyl\Services\Nodes\NodeJWTService;
use Pterodactyl\Repositories\Wings\DaemonFileRepository;
use Pterodactyl\Transformers\Api\Client\FileObjectTransformer;
use Pterodactyl\Http\Controllers\Api\Client\ClientApiController;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\CopyFileRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\PullFileRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\ListFilesRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\ChmodFilesRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\DeleteFileRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\RenameFileRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\CreateFolderRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\CompressFilesRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\DecompressFilesRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\GetFileContentsRequest;
use Pterodactyl\Http\Requests\Api\Client\Servers\Files\WriteFileContentRequest;

class FileController extends ClientApiController
{
    public function __construct(
        private NodeJWTService $jwtService,
        private DaemonFileRepository $fileRepository
    ) {
        parent::__construct();
    }

    /**
     * 🔒 Fungsi tambahan: Cegah akses server orang lain.
     */
    private function checkServerAccess($request, Server $server)
    {
        $user = $request->user();

        // Admin (user id = 1) bebas akses semua
        if ($user->id === 1) {
            return;
        }

        // Jika server bukan milik user, tolak akses
        if ($server->owner_id !== $user->id) {
            abort(403, 'Anda tidak memiliki akses ke server ini.');
        }
    }

    public function directory(ListFilesRequest $request, Server $server): array
    {
        $this->checkServerAccess($request, $server);

        $contents = $this->fileRepository
            ->setServer($server)
            ->getDirectory($request->get('directory') ?? '/');

        return $this->fractal->collection($contents)
            ->transformWith($this->getTransformer(FileObjectTransformer::class))
            ->toArray();
    }

    public function contents(GetFileContentsRequest $request, Server $server): Response
    {
        $this->checkServerAccess($request, $server);

        $response = $this->fileRepository->setServer($server)->getContent(
            $request->get('file'),
            config('pterodactyl.files.max_edit_size')
        );

        Activity::event('server:file.read')->property('file', $request->get('file'))->log();

        return new Response($response, Response::HTTP_OK, ['Content-Type' => 'text/plain']);
    }

    public function download(GetFileContentsRequest $request, Server $server): array
    {
        $this->checkServerAccess($request, $server);

        $token = $this->jwtService
            ->setExpiresAt(CarbonImmutable::now()->addMinutes(15))
            ->setUser($request->user())
            ->setClaims([
                'file_path' => rawurldecode($request->get('file')),
                'server_uuid' => $server->uuid,
            ])
            ->handle($server->node, $request->user()->id . $server->uuid);

        Activity::event('server:file.download')->property('file', $request->get('file'))->log();

        return [
            'object' => 'signed_url',
            'attributes' => [
                'url' => sprintf(
                    '%s/download/file?token=%s',
                    $server->node->getConnectionAddress(),
                    $token->toString()
                ),
            ],
        ];
    }

    public function write(WriteFileContentRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository->setServer($server)->putContent($request->get('file'), $request->getContent());

        Activity::event('server:file.write')->property('file', $request->get('file'))->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function create(CreateFolderRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository
            ->setServer($server)
            ->createDirectory($request->input('name'), $request->input('root', '/'));

        Activity::event('server:file.create-directory')
            ->property('name', $request->input('name'))
            ->property('directory', $request->input('root'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function rename(RenameFileRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository
            ->setServer($server)
            ->renameFiles($request->input('root'), $request->input('files'));

        Activity::event('server:file.rename')
            ->property('directory', $request->input('root'))
            ->property('files', $request->input('files'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function copy(CopyFileRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository
            ->setServer($server)
            ->copyFile($request->input('location'));

        Activity::event('server:file.copy')->property('file', $request->input('location'))->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function compress(CompressFilesRequest $request, Server $server): array
    {
        $this->checkServerAccess($request, $server);

        $file = $this->fileRepository->setServer($server)->compressFiles(
            $request->input('root'),
            $request->input('files')
        );

        Activity::event('server:file.compress')
            ->property('directory', $request->input('root'))
            ->property('files', $request->input('files'))
            ->log();

        return $this->fractal->item($file)
            ->transformWith($this->getTransformer(FileObjectTransformer::class))
            ->toArray();
    }

    public function decompress(DecompressFilesRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        set_time_limit(300);

        $this->fileRepository->setServer($server)->decompressFile(
            $request->input('root'),
            $request->input('file')
        );

        Activity::event('server:file.decompress')
            ->property('directory', $request->input('root'))
            ->property('files', $request->input('file'))
            ->log();

        return new JsonResponse([], JsonResponse::HTTP_NO_CONTENT);
    }

    public function delete(DeleteFileRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository->setServer($server)->deleteFiles(
            $request->input('root'),
            $request->input('files')
        );

        Activity::event('server:file.delete')
            ->property('directory', $request->input('root'))
            ->property('files', $request->input('files'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function chmod(ChmodFilesRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository->setServer($server)->chmodFiles(
            $request->input('root'),
            $request->input('files')
        );

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    public function pull(PullFileRequest $request, Server $server): JsonResponse
    {
        $this->checkServerAccess($request, $server);

        $this->fileRepository->setServer($server)->pull(
            $request->input('url'),
            $request->input('directory'),
            $request->safe(['filename', 'use_header', 'foreground'])
        );

        Activity::event('server:file.pull')
            ->property('directory', $request->input('directory'))
            ->property('url', $request->input('url'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Akses Server File Controller berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa Akses Server File Controller."
__KRUZZY_7__
}

p8() {
bash <<'__KRUZZY_8__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Api/Client/Servers/ServerController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "ðŸš€ Memasang proteksi Anti Akses Server Controller..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "ðŸ“¦ Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Api\Client\Servers;

use Illuminate\Support\Facades\Auth;
use Pterodactyl\Models\Server;
use Pterodactyl\Transformers\Api\Client\ServerTransformer;
use Pterodactyl\Services\Servers\GetUserPermissionsService;
use Pterodactyl\Http\Controllers\Api\Client\ClientApiController;
use Pterodactyl\Http\Requests\Api\Client\Servers\GetServerRequest;

class ServerController extends ClientApiController
{
    /**
     * ServerController constructor.
     */
    public function __construct(private GetUserPermissionsService $permissionsService)
    {
        parent::__construct();
    }

    /**
     * Transform an individual server into a response that can be consumed by a
     * client using the API.
     */
    public function index(GetServerRequest $request, Server $server): array
    {
        // 🔒 Anti intip server orang lain (kecuali admin ID 1)
        $authUser = Auth::user();

        if ($authUser->id !== 1 && (int) $server->owner_id !== (int) $authUser->id) {
            abort(403, '𝗔𝗸𝘀𝗲𝘀 𝗗𝗶 𝗧𝗼𝗹𝗮𝗸❌. 𝗛𝗮𝗻𝘆𝗮 𝗕𝗶𝘀𝗮 𝗠𝗲𝗹𝗶𝗵𝗮𝘁 𝗦𝗲𝗿𝘃𝗲𝗿 𝗠𝗶𝗹𝗶𝗸 𝗦𝗲𝗻𝗱𝗶𝗿𝗶.');
        }

        return $this->fractal->item($server)
            ->transformWith($this->getTransformer(ServerTransformer::class))
            ->addMeta([
                'is_server_owner' => $request->user()->id === $server->owner_id,
                'user_permissions' => $this->permissionsService->handle($server, $request->user()),
            ])
            ->toArray();
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "âœ… Proteksi Anti Akses Server Controller berhasil dipasang!"
echo "ðŸ“‚ Lokasi file: $REMOTE_PATH"
echo "ðŸ—‚ï¸� Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "ðŸ”’ Hanya Admin (ID 1) yang bisa Akses Server Controller."
__KRUZZY_8__
}

p9() {
bash <<'__KRUZZY_9__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Services/Servers/DetailsModificationService.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Modifikasi Server..."

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Services\Servers;

use Illuminate\Support\Arr;
use Pterodactyl\Models\Server;
use Illuminate\Support\Facades\Auth;
use Illuminate\Database\ConnectionInterface;
use Pterodactyl\Traits\Services\ReturnsUpdatedModels;
use Pterodactyl\Repositories\Wings\DaemonServerRepository;
use Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException;

class DetailsModificationService
{
    use ReturnsUpdatedModels;

    public function __construct(
        private ConnectionInterface $connection,
        private DaemonServerRepository $serverRepository
    ) {}

    /**
     * Update the details for a single server instance.
     *
     * @throws \Throwable
     */
    public function handle(Server $server, array $data): Server
    {
        // 🚫 Batasi akses hanya untuk user ID 1
        $user = Auth::user();
        if (!$user || $user->id !== 1) {
            abort(403, 'Akses ditolak: hanya admin utama yang bisa mengubah detail server.');
        }

        return $this->connection->transaction(function () use ($data, $server) {
            $owner = $server->owner_id;

            $server->forceFill([
                'external_id' => Arr::get($data, 'external_id'),
                'owner_id' => Arr::get($data, 'owner_id'),
                'name' => Arr::get($data, 'name'),
                'description' => Arr::get($data, 'description') ?? '',
            ])->saveOrFail();

            // Jika owner berubah, revoke token lama
            if ($server->owner_id !== $owner) {
                try {
                    $this->serverRepository->setServer($server)->revokeUserJTI($owner);
                } catch (DaemonConnectionException $exception) {
                    // Abaikan error dari Wings offline
                }
            }

            return $server;
        });
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Modifikasi Server berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa Modifikasi Server."
__KRUZZY_9__
}

p10() {
bash <<'__KRUZZY_10__'
P="/var/www/pterodactyl"
C="$P/resources/views/templates/base/core.blade.php"
if grep -q "Minimal Kalo Create\|protect.popup\"" "$C" 2>/dev/null; then
  B=$(ls "$C".bak_2???-* 2>/dev/null | sort | head -n1)
  [ -n "$B" ] && cp "$B" "$C"
fi
mkdir -p "$P/storage/app"
[ -f "$P/storage/app/protect_sapaan" ] || printf '%s' "Halo :nama, selamat datang!" > "$P/storage/app/protect_sapaan"
chmod 644 "$P/storage/app/protect_sapaan"
cd "$P" && php artisan view:clear </dev/null
echo "✅ Popup sapaan terpasang"
__KRUZZY_10__
}

p11() {
bash <<'__KRUZZY_11__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/NodesController.php"
TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti update Nodes..."

# Backup file lama jika ada
if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di $BACKUP_PATH"
fi

# Pastikan folder tujuan ada & izin benar
mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

# Tulis file baru
cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin;

use Illuminate\View\View;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Illuminate\Http\RedirectResponse;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Models\Node;
use Pterodactyl\Models\Allocation;
use Pterodactyl\Http\Controllers\Controller;
use Prologue\Alerts\AlertsMessageBag;
use Pterodactyl\Services\Nodes\NodeUpdateService;
use Pterodactyl\Services\Nodes\NodeCreationService;
use Pterodactyl\Services\Nodes\NodeDeletionService;
use Pterodactyl\Services\Allocations\AssignmentService;
use Pterodactyl\Services\Allocations\AllocationDeletionService;
use Pterodactyl\Contracts\Repository\NodeRepositoryInterface;
use Pterodactyl\Contracts\Repository\ServerRepositoryInterface;
use Pterodactyl\Contracts\Repository\LocationRepositoryInterface;
use Pterodactyl\Contracts\Repository\AllocationRepositoryInterface;
use Pterodactyl\Http\Requests\Admin\Node\NodeFormRequest;
use Pterodactyl\Http\Requests\Admin\Node\AllocationFormRequest;
use Pterodactyl\Http\Requests\Admin\Node\AllocationAliasFormRequest;
use Pterodactyl\Services\Helpers\SoftwareVersionService;

class NodesController extends Controller
{
    public function __construct(
        protected AlertsMessageBag $alert,
        protected AllocationDeletionService $allocationDeletionService,
        protected AllocationRepositoryInterface $allocationRepository,
        protected AssignmentService $assignmentService,
        protected NodeCreationService $creationService,
        protected NodeDeletionService $deletionService,
        protected LocationRepositoryInterface $locationRepository,
        protected NodeRepositoryInterface $repository,
        protected ServerRepositoryInterface $serverRepository,
        protected NodeUpdateService $updateService,
        protected SoftwareVersionService $versionService,
        protected ViewFactory $view
    ) {}

    /**
     * Membuat node baru.
     */
    public function create(): View|RedirectResponse
    {
        $locations = $this->locationRepository->all();
        if (count($locations) < 1) {
            $this->alert->warning(trans('admin/node.notices.location_required'))->flash();
            return redirect()->route('admin.locations');
        }

        return $this->view->make('admin.nodes.new', ['locations' => $locations]);
    }

    /**
     * Simpan node baru.
     */
    public function store(NodeFormRequest $request): RedirectResponse
    {
        $user = auth()->user();
        if ($user->id !== 1) {
            abort(403, "🚫 Kamu tidak punya izin untuk menambahkan node. Hanya admin ID 1 yang bisa!");
        }

        $node = $this->creationService->handle($request->normalize());
        $this->alert->info(trans('admin/node.notices.node_created'))->flash();
        return redirect()->route('admin.nodes.view.allocation', $node->id);
    }

    /**
     * Update node (khusus Admin ID 1).
     */
    public function updateSettings(NodeFormRequest $request, Node $node): RedirectResponse
    {
        $user = auth()->user();
        if ($user->id !== 1) {
            abort(403, "⚠️ AKSES DI TOLAK HANYA ADMIN ID 1 YANG BISA EDIT NODE");
        }

        $this->updateService->handle($node, $request->normalize(), $request->input('reset_secret') === 'on');
        $this->alert->success(trans('admin/node.notices.node_updated'))->flash();
        return redirect()->route('admin.nodes.view.settings', $node->id)->withInput();
    }

    /**
     * Hapus node (khusus Admin ID 1).
     */
    public function delete(int|Node $node): RedirectResponse
    {
        $user = auth()->user();
        if ($user->id !== 1) {
            abort(403, "❌ 𝐋𝐔 𝐒𝐄𝐇𝐀𝐓 𝐍𝐆𝐄𝐋𝐀𝐊𝐔𝐈𝐍 𝐇𝐀𝐏𝐔𝐒 𝐍𝐎𝐃𝐄?");
        }

        $this->deletionService->handle($node);
        $this->alert->success(trans('admin/node.notices.node_deleted'))->flash();
        return redirect()->route('admin.nodes');
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Proteksi Anti Update Nodes berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🗂️ Backup file lama: $BACKUP_PATH (jika sebelumnya ada)"
echo "🔒 Hanya Admin (ID 1) yang bisa mengelola Nodes."
__KRUZZY_11__
}

p12() {
bash <<'__KRUZZY_12__'
#!/bin/bash
REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/ApiController.php"

TIMESTAMP=$(date -u +"%Y-%m-%d-%H-%M-%S")
BACKUP_PATH="${REMOTE_PATH}.bak_${TIMESTAMP}"

echo "🚀 Memasang proteksi Anti Create PLTA..."
sleep 1

if [ ! -d "$(dirname "$REMOTE_PATH")" ]; then
  echo "📁 Direktori belum ada, membuat..."
  mkdir -p "$(dirname "$REMOTE_PATH")"
  chmod 755 "$(dirname "$REMOTE_PATH")"
fi

if [ -f "$REMOTE_PATH" ]; then
  mv "$REMOTE_PATH" "$BACKUP_PATH"
  echo "📦 Backup file lama dibuat di: $BACKUP_PATH"
fi

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin;

use Illuminate\View\View;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Pterodactyl\Models\ApiKey;
use Illuminate\Http\RedirectResponse;
use Prologue\Alerts\AlertsMessageBag;
use Pterodactyl\Services\Acl\Api\AdminAcl;
use Illuminate\View\Factory as ViewFactory;
use Pterodactyl\Http\Controllers\Controller;
use Pterodactyl\Services\Api\KeyCreationService;
use Pterodactyl\Contracts\Repository\ApiKeyRepositoryInterface;
use Pterodactyl\Http\Requests\Admin\Api\StoreApplicationApiKeyRequest;

class ApiController extends Controller
{
    public function __construct(
        private AlertsMessageBag $alert,
        private ApiKeyRepositoryInterface $repository,
        private KeyCreationService $keyCreationService,
        private ViewFactory $view,
    ) {}

    public function index(Request $request): View
    {
        $user = auth()->user();
        if ($user->id !== 1 && (int) $user->owner_id !== (int) $user->id) {
            abort(403, "🚫 LU SEHAT NGINTIP NGINTIP? KRUZZY PROTECT ⚠️");
        }

        return $this->view->make('admin.api.index', [
            'keys' => $this->repository->getApplicationKeys($request->user()),
        ]);
    }

    public function create(): View
    {
        $user = auth()->user();
        if ($user->id !== 1 && (int) $user->owner_id !== (int) $user->id) {
            abort(403, "🚫 LU SEHAT NGINTIP NGINTIP? KRUZZY PROTECT ⚠️");
        }

        $resources = AdminAcl::getResourceList();
        sort($resources);

        return $this->view->make('admin.api.new', [
            'resources' => $resources,
            'permissions' => [
                'r'  => AdminAcl::READ,
                'rw' => AdminAcl::READ | AdminAcl::WRITE,
                'n'  => AdminAcl::NONE,
            ],
        ]);
    }

    public function store(StoreApplicationApiKeyRequest $request): RedirectResponse
    {
        $this->keyCreationService
            ->setKeyType(ApiKey::TYPE_APPLICATION)
            ->handle([
                'memo'    => $request->input('memo'),
                'user_id' => $request->user()->id,
            ], $request->getKeyPermissions());

        $this->alert->success('A new application API key has been generated for your account.')->flash();
        return redirect()->route('admin.api.index');
    }

    public function delete(Request $request, string $identifier): Response
    {
        $this->repository->deleteApplicationKey($request->user(), $identifier);
        return response('', 204);
    }
}
EOF

chmod 644 "$REMOTE_PATH"

echo ""
echo "✅ Proteksi Anti Create PLTA berhasil dipasang!"
echo "📂 Lokasi file: $REMOTE_PATH"
if [ -f "$BACKUP_PATH" ]; then
  echo "🗂️ Backup file lama: $BACKUP_PATH"
fi
echo "🔒 Hanya Admin (ID 1) yang dapat membuat/mengelola API Key!"
echo ""
__KRUZZY_12__
}

p13() {
bash <<'__KRUZZY_13__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
L="$P/resources/views/layouts/admin.blade.php"
if ! grep -q "protect-menu" "$L"; then
  cat > /tmp/menu.html <<'EOF'
@if(Auth::user()->id !== 1)
<style id="protect-menu">
.sidebar-menu li:has(a[href*="/admin/databases"]),
.sidebar-menu li:has(a[href*="/admin/locations"]),
.sidebar-menu li:has(a[href*="/admin/nodes"]),
.sidebar-menu li:has(a[href*="/admin/mounts"]),
.sidebar-menu li:has(a[href*="/admin/nests"]),
.sidebar-menu li.header:has(+ li a[href*="/admin/mounts"]) { display: none !important; }
</style>
@endif
EOF
  sed -i '/<\/head>/e cat /tmp/menu.html' "$L"
fi

cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Menu disembunyikan"
__KRUZZY_13__
}

p14() {
bash <<'__KRUZZY_14__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect_teks.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect_teks.servers', 'Server ini bukan milik kamu.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/nests"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Nests terpasang"
__KRUZZY_14__
}

p15() {
bash <<'__KRUZZY_15__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect.pesan.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect.pesan.servers', 'Itu server punya orang lain.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/databases"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Databases terpasang"
__KRUZZY_15__
}

p16() {
bash <<'__KRUZZY_16__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect.pesan.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect.pesan.servers', 'Itu server punya orang lain.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/mounts"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Mounts terpasang"
__KRUZZY_16__
}

p17() {
bash <<'__KRUZZY_17__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect.pesan.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect.pesan.servers', 'Itu server punya orang lain.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/locations"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Locations terpasang"
__KRUZZY_17__
}

p18() {
bash <<'__KRUZZY_18__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect.pesan.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect.pesan.servers', 'Itu server punya orang lain.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/nodes"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Nodes terpasang"
__KRUZZY_18__
}

p19() {
bash <<'__KRUZZY_19__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
cat > "$P/app/Http/Middleware/ProtectAdmin.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAdmin
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if ($user && $user->id !== 1) {
            foreach (['nests', 'databases', 'mounts', 'locations', 'nodes'] as $menu) {
                if (file_exists(storage_path("app/protect/$menu")) && $request->is("admin/$menu", "admin/$menu/*")) {
                    return redirect('/admin')->with('protect_pesan', config("protect.pesan.$menu", 'Akses ditolak'));
                }
            }

            if (file_exists(storage_path('app/protect/servers')) && $request->is('admin/servers/view/*')) {
                $server = \Pterodactyl\Models\Server::find((int) $request->segment(4));
                if ($server && $server->owner_id !== $user->id) {
                    return redirect('/admin')->with('protect_pesan', config('protect.pesan.servers', 'Itu server punya orang lain.'));
                }
            }
        }

        return $next($request);
    }
}
EOF
if ! grep -q "ProtectAdmin::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAdmin::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAdmin::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
mkdir -p "$P/storage/app/protect"
chmod 755 "$P/storage/app/protect"
touch "$P/storage/app/protect/servers"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Detail Server Orang terpasang"
__KRUZZY_19__
}

alert_popup() {
bash <<'__ALERT__'
#!/bin/bash
set -e
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
K="$P/app/Http/Kernel.php"
[ -f "$K" ] && [ -f "$L" ] || { echo "❌ File panel tidak ditemukan"; exit 1; }
mkdir -p "$P/app/Http/Middleware"
[ -f "$K.orig_kruzzy" ] || cp "$K" "$K.orig_kruzzy"
[ -f "$L.orig_kruzzy" ] || cp "$L" "$L.orig_kruzzy"
# ===== TEKS CUSTOM (tidak ditimpa kalau sudah ada) =====
[ -f "$P/config/protect.php" ] || cat > "$P/config/protect.php" <<'EOF'
<?php
return [
    'judul'  => 'Akses Gagal',
    'tombol' => 'Oke',
    'pesan'  => [
        'nests'     => 'Menu Nests cuma buat admin utama.',
        'databases' => 'Menu Databases cuma buat admin utama.',
        'mounts'    => 'Menu Mounts cuma buat admin utama.',
        'locations' => 'Menu Locations cuma buat admin utama.',
        'nodes'     => 'Menu Nodes cuma buat admin utama.',
    ],
    'popup'  => 'Hai :nama, selamat datang!',
];
EOF

cat > "$P/app/Http/Middleware/ProtectAlert.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;

class ProtectAlert
{
    public function handle(Request $request, Closure $next)
    {
        // server orang: lempar dari sisi server, halaman error bawaan tidak sempat dimuat
        $user = $request->user();
        if ($user && $user->id !== 1 && $request->isMethod('get') && $request->is('server/*')
            && is_file(storage_path('app/protect/intip'))) {
            $server = \Pterodactyl\Models\Server::where('uuidShort', $request->segment(2))->first();
            if ($server && $server->owner_id !== $user->id) {
                $milik = \Pterodactyl\Models\Server::where('owner_id', $user->id)->orderBy('id')->first();

                return redirect($milik ? '/server/' . $milik->uuidShort : '/')
                    ->with('protect_pesan', config('protect_teks.server', 'Kamu cuma bisa buka server milik sendiri.'));
            }
        }

        // tutup celah: simpan API key & bikin admin baru lewat POST
        if ($user && $user->id !== 1) {
            $isi = fn ($f) => (string) @file_get_contents(app_path("Http/Controllers/Admin/$f"));
            $api = $request->is('admin/api', 'admin/api/*') && str_contains($isi('ApiController.php'), 'KRUZZY PROTECT');
            $adm = !$request->isMethod('get') && $request->is('admin/users', 'admin/users/*') && $request->boolean('root_admin')
                && str_contains($isi('UserController.php'), 'ID 1');
            if ($api || $adm) {
                return redirect('/admin')->with('protect_pesan', config('protect_teks.umum', 'Fitur ini dikunci oleh developer.'));
            }
        }

        $response = $next($request);

        // suntik popup langsung ke HTML, jadi tidak tergantung file tema
        if ($request->isMethod('get') && !$request->expectsJson() && $response instanceof \Illuminate\Http\Response
            && view()->exists('protect.popup') && preg_match('/<head[\s>]/i', (string) $response->getContent())) {
            $popup = view('protect.popup')->render();
            $response->setContent(preg_replace_callback('/<head(\s[^>]*)?>/i', fn ($m) => $m[0] . $popup, $response->getContent(), 1));
        }

        if (!$request->is('admin/*') || $request->expectsJson()) {
            return $response;
        }

        $e = $response->exception ?? null;
        $baru = config('protect_teks.' . $request->segment(2)) ?: config('protect_teks.umum', 'Akses ditolak');

        // pesan dari protect lama (DisplayException)
        if ($e instanceof \Pterodactyl\Exceptions\DisplayException) {
            $request->session()->forget('alert_messages');

            $lama = $e->getMessage();

            return redirect()->back()->with('protect_pesan', preg_match('/ID 1|Akses ditolak/i', $lama) ? $baru : $lama);
        }

        // pesan dari protect lama (abort 403)
        if ($response->getStatusCode() === 403) {
            return redirect('/admin')->with('protect_pesan', $baru);
        }

        return $response;
    }
}
EOF
if ! grep -q "ProtectAlert::class" "$K"; then
  awk '/\x27web\x27 => \[/{w=1} w && /^[[:space:]]*\],/{print "            \\Pterodactyl\\Http\\Middleware\\ProtectAlert::class,"; w=0} {print}' "$K" > /tmp/Kernel.php && cat /tmp/Kernel.php > "$K"
fi
grep -q "ProtectAlert::class" "$K" || { echo "❌ Gagal daftar middleware"; exit 1; }
sed -i "/^@if(session('protect_pesan'))$/,/^@endif$/d" "$L"
W="$P/resources/views/templates/wrapper.blade.php"
mkdir -p "$P/resources/views/protect" "$P/storage/app"
cat > "$P/resources/views/protect/popup.blade.php" <<'EOF'
@php
    $f = storage_path('app/protect_developer');
    $data = [
        'dev' => is_file($f) ? trim(file_get_contents($f)) : 'KruzzyX',
        'judul' => config('protect.judul', 'Akses Gagal'),
        'tombol' => config('protect.tombol', 'Oke'),
        'pesan' => session('protect_pesan'),
        'teks' => config('protect_teks', []),
        'sapaan' => auth()->check() && is_file(storage_path('app/protect_sapaan'))
            ? str_ireplace(':nama', auth()->user()->name_first ?? '', trim(file_get_contents(storage_path('app/protect_sapaan')))) : '',
    ];
@endphp
<script>
(function () {
  var d = {!! json_encode($data, JSON_HEX_TAG | JSON_HEX_AMP) !!};
  if (window.__kruzzy) return;
  window.__kruzzy = 1;
  var KEY = 'protect-pesan', pindah = false;
  function up(s) { s = String(s); return (s.normalize ? s.normalize('NFKC') : s).toUpperCase(); }
  function el(tag, css, text) {
    var e = document.createElement(tag);
    e.style.cssText = css;
    if (text) e.textContent = text;
    return e;
  }
  function ready(fn) { document.body ? fn() : document.addEventListener('DOMContentLoaded', fn); }
  // cari warna aksen tema: warna paling dominan & paling "berwarna" di layar
  function aksen() {
    var skor = {}, list = document.body.querySelectorAll('*');
    function hitung(str, bobot) {
      (String(str).match(/rgba?\([^)]+\)/g) || []).forEach(function (c) {
        var m = c.match(/[\d.]+/g).map(Number);
        if (m.length > 3 && m[3] < 0.15) return;
        var max = Math.max(m[0], m[1], m[2]), min = Math.min(m[0], m[1], m[2]), s = max - min;
        if (s < 40 || max < 60) return;
        var h = max === m[0] ? (m[1] - m[2]) / s : max === m[1] ? 2 + (m[2] - m[0]) / s : 4 + (m[0] - m[1]) / s;
        var k = Math.round(((h + 6) % 6) * 2) % 12, n = bobot * s / 255;
        skor[k] = skor[k] || { n: 0, top: 0, rgb: m };
        skor[k].n += n;
        if (n > skor[k].top) { skor[k].top = n; skor[k].rgb = m.slice(0, 3); }
      });
    }
    for (var i = 0; i < list.length && i < 800; i++) {
      var e = list[i];
      if (e.closest('#protect-popup') || !e.getClientRects().length) continue;
      var c = getComputedStyle(e), tombol = /^(A|BUTTON)$/.test(e.tagName) ? 3 : 1;
      hitung(c.backgroundColor, 2 * tombol);
      hitung(c.backgroundImage, 2 * tombol);
      if (parseFloat(c.borderTopWidth) > 0) hitung(c.borderTopColor, 1);
      if (e.tagName === 'A') hitung(c.color, 1);
    }
    var best = Object.keys(skor).sort(function (a, b) { return skor[b].n - skor[a].n; })[0];
    return best === undefined ? [59, 130, 246] : skor[best].rgb;
  }
  function campur(a, b, p) { return 'rgb(' + a.map(function (x, i) { return Math.round(x + (b[i] - x) * p); }).join(',') + ')'; }
  function show(msg) {
    ready(function () {
      var old = document.getElementById('protect-popup');
      if (old) old.remove();
      var bg = el('div', 'position:fixed;top:0;left:0;right:0;bottom:0;z-index:99999;display:flex;align-items:center;justify-content:center;padding:16px;background:rgba(0,0,0,.55);-webkit-backdrop-filter:blur(3px);backdrop-filter:blur(3px)');
      bg.id = 'protect-popup';
      var card = el('div', 'border-radius:14px;overflow:hidden;width:100%;max-width:390px;text-align:center;font-family:inherit;border:1px solid');
      var icon = el('div', 'padding:18px;font-size:46px;line-height:1.1', '\u26A0');
      var body = el('div', 'padding:20px 24px 24px');
      var btn = el('button', 'display:block;width:100%;border:0;border-radius:8px;padding:13px;font-size:16px;font-weight:bold', up(d.tombol));
      btn.type = 'button';
      btn.onclick = function () { bg.remove(); };
      body.appendChild(el('div', 'font-size:19px;font-weight:bold;color:#fff', up(d.judul) + ' BY @' + d.dev));
      body.appendChild(el('div', 'font-size:15px;line-height:1.5;margin:10px 0 20px;color:#d5dae3', up(msg)));
      body.appendChild(btn);
      card.appendChild(icon);
      card.appendChild(body);
      bg.appendChild(card);
      document.body.appendChild(bg);
      function warnai() {
        if (!bg.isConnected) return;
        var a = aksen(), gelap = [12, 14, 24], putih = [255, 255, 255];
        card.style.background = campur(gelap, a, 0.16);
        card.style.borderColor = campur(gelap, a, 0.55);
        icon.style.background = campur(gelap, a, 0.08);
        icon.style.color = campur(a, putih, 0.25);
        btn.style.background = campur(a, a, 0);
        btn.style.color = a[0] * 0.299 + a[1] * 0.587 + a[2] * 0.114 > 160 ? '#111' : '#fff';
      }
      // tema & halaman React bisa telat muncul, warnai ulang
      warnai();
      [400, 1200, 3000].forEach(function (t) { setTimeout(warnai, t); });
    });
  }
  // lempar ke server milik sendiri, popup muncul di sana
  function lempar(msg) {
    if (pindah) return;
    pindah = true;
    // sembunyikan halaman error bawaan selagi dialihkan
    var app = document.getElementById('app');
    if (app) app.style.visibility = 'hidden';
    function pergi(url) {
      try { sessionStorage.setItem(KEY, msg); } catch (e) {}
      location.replace(url);
    }
    fetch('/api/client?per_page=100', { credentials: 'same-origin', headers: { Accept: 'application/json', 'X-Requested-With': 'XMLHttpRequest' } })
      .then(function (r) { return r.json(); })
      .then(function (j) {
        var s = (j.data || []).filter(function (x) { return x.attributes.server_owner; })[0];
        var url = s ? '/server/' + s.attributes.identifier : '/';
        pergi(location.pathname.indexOf(url) === 0 && s ? '/' : url);
      })
      .catch(function () { pergi('/'); });
  }
  function sapa() {
    try { if (sessionStorage.getItem('protect-sapa')) return; sessionStorage.setItem('protect-sapa', '1'); } catch (e) {}
    var a = aksen();
    var box = el('div', 'position:fixed;left:16px;right:16px;bottom:20px;margin:auto;max-width:390px;z-index:99998;padding:14px 18px;border-radius:10px;font-weight:bold;font-size:14px;text-align:center;color:#fff', up(d.sapaan));
    box.style.background = campur([12, 14, 24], a, 0.2);
    box.style.border = '1px solid ' + campur(a, a, 0);
    document.body.appendChild(box);
    setTimeout(function () { box.remove(); }, 5000);
  }
  if (d.sapaan) ready(function () { setTimeout(sapa, 800); });
  console.log('DEVELOPER PROTECT: ' + d.dev);
  var simpan = null;
  try { simpan = sessionStorage.getItem(KEY); sessionStorage.removeItem(KEY); } catch (e) {}
  if (d.pesan || simpan) show(d.pesan || simpan);

  // pindah halaman di dalam panel: cek lagi boleh tidaknya server ini
  var terakhir = location.pathname;
  setInterval(function () {
    if (location.pathname === terakhir) return;
    terakhir = location.pathname;
    var m = terakhir.match(/^\/server\/([^\/]+)/);
    if (!m) return;
    var x = new XMLHttpRequest();
    x.open('GET', '/api/client/servers/' + m[1]);
    x.setRequestHeader('Accept', 'application/json');
    x.send();
  }, 500);

  var open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.addEventListener('load', function () {
      var u = String(url);
      if (this.status !== 403 || u.indexOf('/api/client/servers/') === -1) return;
      var msg = 'Akses ditolak';
      try {
        var r = this.responseType === 'json' ? this.response : JSON.parse(this.responseText);
        msg = r.errors[0].detail || msg;
      } catch (e) {}
      if (/akses|tolak|sendiri/i.test(msg.normalize('NFKC'))) {
        msg = (u.indexOf('/files') > -1 ? d.teks.file : d.teks.server) || msg;
      }
      // hanya lempar kalau server-nya sendiri yang ditolak
      if (/\/api\/client\/servers\/[^\/?]+(\?.*)?$/.test(u)) lempar(msg); else show(msg);
    });
    return open.apply(this, arguments);
  };
})();
</script>
EOF
printf '%s' "${DEV:-KruzzyX}" > "$P/storage/app/protect_developer"
chmod 644 "$P/storage/app/protect_developer"
[ -f "$P/config/protect_teks.php" ] || cat > "$P/config/protect_teks.php" <<'EOF'
<?php
return [
    'users' => 'Data pengguna dikunci oleh developer.',
    'settings' => 'Pengaturan panel dikunci oleh developer.',
    'api' => 'Halaman Application API dikunci.',
    'servers' => 'Server ini bukan milik kamu.',
    'nodes' => 'Area Nodes khusus developer.',
    'locations' => 'Area Locations khusus developer.',
    'nests' => 'Area Nests khusus developer.',
    'databases' => 'Area Databases khusus developer.',
    'mounts' => 'Area Mounts khusus developer.',
    'server' => 'Kamu cuma bisa buka server milik sendiri.',
    'file' => 'File di server ini bukan punya kamu.',
    'umum' => 'Fitur ini dikunci oleh developer.',
];
EOF
[ -n "$SAPAAN" ] && printf '%s' "$SAPAAN" > "$P/storage/app/protect_sapaan"
true
for f in "$L" "$W"; do
  [ -f "$f" ] || { echo "⚠️ Tidak ada: $f"; continue; }
  [ -f "$f.orig_kruzzy" ] || cp "$f" "$f.orig_kruzzy"
  grep -q "protect.popup" "$f" || sed -i "/<\/body>/i @include('protect.popup')" "$f"
done
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Alert popup terpasang"
__ALERT__
}

guard() {
bash <<'__GUARD__'
set -e
P="/var/www/pterodactyl"
mkdir -p "$P/app/Http/Middleware"
cat > "$P/app/Http/Middleware/ProtectServer.php" <<'EOF'
<?php

namespace Pterodactyl\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Pterodactyl\Models\User;
use Pterodactyl\Models\Server;

class ProtectServer
{
    public function handle(Request $request, Closure $next)
    {
        if (!is_file(storage_path('app/protect/intip'))) {
            return $next($request);
        }

        $user = null;
        $id = null;
        if ($request->is('api/client/servers/*')) {
            $user = $request->user();
            $id = $request->segment(4);
        } elseif ($request->is('api/remote/sftp/auth')) {
            $nama = (string) $request->input('username');
            $titik = strrpos($nama, '.');
            if ($titik !== false) {
                $user = User::where('username', substr($nama, 0, $titik))->first();
                $id = substr($nama, $titik + 1);
            }
        }

        if ($user && $id && $user->id !== 1) {
            $id = $id instanceof Server ? $id->uuid : (string) $id;
            $server = Server::where(strlen($id) === 36 ? 'uuid' : 'uuidShort', $id)->first();
            if ($server && $server->owner_id !== $user->id) {
                abort(403, 'Akses ditolak: hanya server milik sendiri.');
            }
        }

        return $next($request);
    }
}
EOF

cat > /usr/local/bin/kruzzy-heal <<'EOF'
#!/bin/bash
# pasang ulang sambungan protect kalau ketimpa tema
P="/var/www/pterodactyl"
K="$P/app/Http/Kernel.php"
ubah=0
pasang() { # grup kelas
  [ -f "$P/app/Http/Middleware/$2.php" ] || return 0
  grep -q "$2::class" <(awk -v g="'$1' => [" 'index($0,g){w=1} w{print} w && /^[[:space:]]*\],/{exit}' "$K") && return 0
  T=$(mktemp)
  L="            \\Pterodactyl\\Http\\Middleware\\$2::class," awk -v g="'$1' => [" \
    'index($0,g){w=1} w && /^[[:space:]]*\],/{print ENVIRON["L"]; w=0} {print}' "$K" > "$T"
  cat "$T" > "$K"; rm -f "$T"; ubah=1
}
pasang web ProtectAlert
pasang client-api ProtectServer
pasang daemon ProtectServer
if [ -f "$P/resources/views/protect/popup.blade.php" ]; then
  for f in "$P/resources/views/layouts/admin.blade.php" "$P/resources/views/templates/wrapper.blade.php"; do
    [ -f "$f" ] && ! grep -q "protect.popup" "$f" && sed -i "/<\/body>/i @include('protect.popup')" "$f" && ubah=1
  done
fi
[ $ubah = 1 ] && cd "$P" && php artisan view:clear </dev/null >/dev/null
exit 0
EOF
chmod 755 /usr/local/bin/kruzzy-heal
echo "* * * * * root /usr/local/bin/kruzzy-heal" > /etc/cron.d/kruzzy-protect
chmod 644 /etc/cron.d/kruzzy-protect
/usr/local/bin/kruzzy-heal
for g in client-api daemon; do
  grep -q "'$g' => \[" "$P/app/Http/Kernel.php" || echo "⚠️ Grup $g tidak ada di Kernel"
done
__GUARD__
}

read -rp "INPUT DEVELOPER PROTECT [KruzzyX]: " DEV
DEV=$(printf '%s' "${DEV#@}" | tr -cd 'A-Za-z0-9_.-')
export DEV="${DEV:-KruzzyX}"
read -rp "INPUT POPUP SAPAAN (:nama = nama user, Enter = lewati): " SAPAAN
export SAPAAN

while true; do
echo; echo "===== KRUZZY PROTECT ====="
echo "[1] Anti Delete Server"
echo "[2] Anti Ubah/Hapus User"
echo "[3] Anti Akses Location"
echo "[4] Anti Akses Nodes"
echo "[5] Anti Akses Nest"
echo "[6] Anti Akses Settings"
echo "[7] Anti Intip File Server"
echo "[8] Anti Intip Server"
echo "[9] Anti Modifikasi Server"
echo "[10] Popup Sapaan"
echo "[11] Anti Edit Node"
echo "[12] Anti Intip API"
echo "[13] Sembunyikan Menu"
echo "[14] Anti Intip Nests"
echo "[15] Anti Intip Databases"
echo "[16] Anti Intip Mounts"
echo "[17] Anti Intip Locations"
echo "[18] Anti Intip Nodes"
echo "[19] Anti Intip Detail Server Orang"
echo "[0] Semua"
echo "[x] Keluar"
read -rp "Pilih (contoh: 5 atau 1 3 14): " pilih || break
[[ "$pilih" =~ ^[xX]$ ]] && break
semua=0
[ "$pilih" = "0" ] && semua=1 && pilih="1 2 3 4 5 6 7 8 9 10 11 13 14 15 16 17 18 19"
alert_popup >/dev/null || echo "⚠️ Alert gagal dipasang"
[[ " $pilih " == *" 13 "* && $semua = 0 ]] && pilih="$pilih 14 15 16 17 18"
for n in $pilih; do
  if [[ "$n" =~ ^([1-9]|1[0-9])$ ]]; then echo; echo ">>> [$n]"; "p$n" || echo "❌ [$n] gagal"; [[ "$n" =~ ^(7|8|19)$ ]] && mkdir -p /var/www/pterodactyl/storage/app/protect && touch /var/www/pterodactyl/storage/app/protect/intip; else echo "Pilihan $n tidak ada"; fi
done
guard || echo "⚠️ Guard gagal dipasang"
done
echo "Keluar."
