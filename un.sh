#!/bin/bash

p1() {
bash <<'__KRUZZY_1__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Services/Servers/ServerDeletionService.php"

echo "🚀 Menghapus proteksi Anti Delete Server..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Services\Servers;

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
        try {
            $this->daemonServerRepository->setServer($server)->delete();
        } catch (DaemonConnectionException $exception) {
            // If there is an error not caused a 404 error and this isn't a forced delete,
            // go ahead and bail out. We specifically ignore a 404 since that can be assumed
            // to be a safe error, meaning the server doesn't exist at all on Wings so there
            // is no reason we need to bail out from that.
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

                    // Oh well, just try to delete the database entry we have from the database
                    // so that the server itself can be deleted. This will leave it dangling on
                    // the host instance, but we couldn't delete it anyways so not sure how we would
                    // handle this better anyways.
                    //
                    // @see https://github.com/pterodactyl/panel/issues/2085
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

echo "✅ Proteksi Anti Delete Server berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_1__
}

p2() {
bash <<'__KRUZZY_2__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/UserController.php"

echo "🚀 Menghapus proteksi Anti Delete User Dan Anti Ubah Data User..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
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
     * @throws \Exception
     * @throws \Pterodactyl\Exceptions\DisplayException
     */
    public function delete(Request $request, User $user): RedirectResponse
    {
        if ($request->user()->id === $user->id) {
            throw new DisplayException($this->translator->get('admin/user.exceptions.user_has_servers'));
        }

        $this->deletionService->handle($user);

        return redirect()->route('admin.users');
    }

    /**
     * Create a user.
     *
     * @throws \Exception
     * @throws \Throwable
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
     * @throws \Pterodactyl\Exceptions\Model\DataValidationException
     * @throws \Pterodactyl\Exceptions\Repository\RecordNotFoundException
     */
    public function update(UserFormRequest $request, User $user): RedirectResponse
    {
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

echo "✅ Menghapus Proteksi Anti Delete User Dan Anti Ubah User berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_2__
}

p3() {
bash <<'__KRUZZY_3__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/LocationController.php"

echo "🚀 Menghapus proteksi Anti Akses Location..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin;

use Illuminate\View\View;
use Pterodactyl\Models\Location;
use Illuminate\Http\RedirectResponse;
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

echo "✅ Menghapus Proteksi Anti Akses Location berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_3__
}

p4() {
bash <<'__KRUZZY_4__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Nodes/NodeController.php"

echo "🚀 Menghapus proteksi Anti Akses Node..."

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

echo "✅ Menghapus Proteksi Anti Akses Node berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_4__
}

p5() {
bash <<'__KRUZZY_5__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Nests/NestController.php"

echo "🚀 Menghapus proteksi Anti Akses Nest..."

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

echo "✅ Menghapus Proteksi Anti Akses Nest berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_5__
}

p6() {
bash <<'__KRUZZY_6__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Admin/Settings/IndexController.php"

echo "🚀 Menghapus proteksi Anti Akses Settings..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Admin\Settings;

use Illuminate\View\View;
use Illuminate\Http\RedirectResponse;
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
        foreach ($request->normalize() as $key => $value) {
            $this->settings->set('settings::' . $key, $value);
        }

        $this->kernel->call('queue:restart');
        $this->alert->success('Panel settings have been updated successfully and the queue worker was restarted to apply these changes.')->flash();

        return redirect()->route('admin.settings');
    }
}

EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Menghapus Proteksi Anti Akses Settings berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_6__
}

p7() {
bash <<'__KRUZZY_7__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Api/Client/Servers/FileController.php"

echo "🚀 Menghapus proteksi Anti Akses Server 1..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Api\Client\Servers;

use Carbon\CarbonImmutable;
use Illuminate\Http\Response;
use Pterodactyl\Models\Server;
use Illuminate\Http\JsonResponse;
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
    /**
     * FileController constructor.
     */
    public function __construct(
        private NodeJWTService $jwtService,
        private DaemonFileRepository $fileRepository
    ) {
        parent::__construct();
    }

    /**
     * Returns a listing of files in a given directory.
     *
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function directory(ListFilesRequest $request, Server $server): array
    {
        $contents = $this->fileRepository
            ->setServer($server)
            ->getDirectory($request->get('directory') ?? '/');

        return $this->fractal->collection($contents)
            ->transformWith($this->getTransformer(FileObjectTransformer::class))
            ->toArray();
    }

    /**
     * Return the contents of a specified file for the user.
     *
     * @throws \Throwable
     */
    public function contents(GetFileContentsRequest $request, Server $server): Response
    {
        $response = $this->fileRepository->setServer($server)->getContent(
            $request->get('file'),
            config('pterodactyl.files.max_edit_size')
        );

        Activity::event('server:file.read')->property('file', $request->get('file'))->log();

        return new Response($response, Response::HTTP_OK, ['Content-Type' => 'text/plain']);
    }

    /**
     * Generates a one-time token with a link that the user can use to
     * download a given file.
     *
     * @throws \Throwable
     */
    public function download(GetFileContentsRequest $request, Server $server): array
    {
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

    /**
     * Writes the contents of the specified file to the server.
     *
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function write(WriteFileContentRequest $request, Server $server): JsonResponse
    {
        $this->fileRepository->setServer($server)->putContent($request->get('file'), $request->getContent());

        Activity::event('server:file.write')->property('file', $request->get('file'))->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    /**
     * Creates a new folder on the server.
     *
     * @throws \Throwable
     */
    public function create(CreateFolderRequest $request, Server $server): JsonResponse
    {
        $this->fileRepository
            ->setServer($server)
            ->createDirectory($request->input('name'), $request->input('root', '/'));

        Activity::event('server:file.create-directory')
            ->property('name', $request->input('name'))
            ->property('directory', $request->input('root'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    /**
     * Renames a file on the remote machine.
     *
     * @throws \Throwable
     */
    public function rename(RenameFileRequest $request, Server $server): JsonResponse
    {
        $this->fileRepository
            ->setServer($server)
            ->renameFiles($request->input('root'), $request->input('files'));

        Activity::event('server:file.rename')
            ->property('directory', $request->input('root'))
            ->property('files', $request->input('files'))
            ->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    /**
     * Copies a file on the server.
     *
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function copy(CopyFileRequest $request, Server $server): JsonResponse
    {
        $this->fileRepository
            ->setServer($server)
            ->copyFile($request->input('location'));

        Activity::event('server:file.copy')->property('file', $request->input('location'))->log();

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    /**
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function compress(CompressFilesRequest $request, Server $server): array
    {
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

    /**
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function decompress(DecompressFilesRequest $request, Server $server): JsonResponse
    {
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

    /**
     * Deletes files or folders for the server in the given root directory.
     *
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function delete(DeleteFileRequest $request, Server $server): JsonResponse
    {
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

    /**
     * Updates file permissions for file(s) in the given root directory.
     *
     * @throws \Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException
     */
    public function chmod(ChmodFilesRequest $request, Server $server): JsonResponse
    {
        $this->fileRepository->setServer($server)->chmodFiles(
            $request->input('root'),
            $request->input('files')
        );

        return new JsonResponse([], Response::HTTP_NO_CONTENT);
    }

    /**
     * Requests that a file be downloaded from a remote location by Wings.
     *
     * @throws \Throwable
     */
    public function pull(PullFileRequest $request, Server $server): JsonResponse
    {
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

echo "✅ Menghapus Proteksi Anti Akses Server 1 berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
rm -f /var/www/pterodactyl/storage/app/protect/intip
__KRUZZY_7__
}

p8() {
bash <<'__KRUZZY_8__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Http/Controllers/Api/Client/Servers/ServerController.php"

echo "🚀 Menghapus proteksi Anti Akses Server 2..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Http\Controllers\Api\Client\Servers;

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

echo "✅ Menghapus Proteksi Anti Akses Server 2 berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
rm -f /var/www/pterodactyl/storage/app/protect/intip
__KRUZZY_8__
}

p9() {
bash <<'__KRUZZY_9__'
#!/bin/bash

REMOTE_PATH="/var/www/pterodactyl/app/Services/Servers/DetailsModificationService.php"

echo "🚀 Menghapus proteksi Anti Modifikasi Detail Server..."

mkdir -p "$(dirname "$REMOTE_PATH")"
chmod 755 "$(dirname "$REMOTE_PATH")"

cat > "$REMOTE_PATH" << 'EOF'
<?php

namespace Pterodactyl\Services\Servers;

use Illuminate\Support\Arr;
use Pterodactyl\Models\Server;
use Illuminate\Database\ConnectionInterface;
use Pterodactyl\Traits\Services\ReturnsUpdatedModels;
use Pterodactyl\Repositories\Wings\DaemonServerRepository;
use Pterodactyl\Exceptions\Http\Connection\DaemonConnectionException;

class DetailsModificationService
{
    use ReturnsUpdatedModels;

    /**
     * DetailsModificationService constructor.
     */
    public function __construct(private ConnectionInterface $connection, private DaemonServerRepository $serverRepository)
    {
    }

    /**
     * Update the details for a single server instance.
     *
     * @throws \Throwable
     */
    public function handle(Server $server, array $data): Server
    {
        return $this->connection->transaction(function () use ($data, $server) {
            $owner = $server->owner_id;

            $server->forceFill([
                'external_id' => Arr::get($data, 'external_id'),
                'owner_id' => Arr::get($data, 'owner_id'),
                'name' => Arr::get($data, 'name'),
                'description' => Arr::get($data, 'description') ?? '',
            ])->saveOrFail();

            // If the owner_id value is changed we need to revoke any tokens that exist for the server
            // on the Wings instance so that the old owner no longer has any permission to access the
            // websockets.
            if ($server->owner_id !== $owner) {
                try {
                    $this->serverRepository->setServer($server)->revokeUserJTI($owner);
                } catch (DaemonConnectionException $exception) {
                    // Do nothing. A failure here is not ideal, but it is likely to be caused by Wings
                    // being offline, or in an entirely broken state. Remember, these tokens reset every
                    // few minutes by default, we're just trying to help it along a little quicker.
                }
            }

            return $server;
        });
    }
}

EOF

chmod 644 "$REMOTE_PATH"

echo "✅ Menghapus Proteksi Anti Modifikasi Detail Server berhasil di hapus!"
echo "📂 Lokasi file: $REMOTE_PATH"
echo "🔒 Berhasil 100%."
__KRUZZY_9__
}

p10() {
bash <<'__KRUZZY_10__'
#!/bin/bash
rm -f /var/www/pterodactyl/storage/app/protect_sapaan
F="/var/www/pterodactyl/resources/views/templates/base/core.blade.php"
B=$(ls "$F".bak_2???-* 2>/dev/null | sort | head -n1)
if [ -n "$B" ]; then cp "$B" "$F" && echo "✅ Dipulihkan dari $B"; else echo "⚠️ Backup tidak ada, dilewati: $F"; fi
cd /var/www/pterodactyl && php artisan view:clear </dev/null
__KRUZZY_10__
}

p11() {
bash <<'__KRUZZY_11__'
#!/bin/bash
F="/var/www/pterodactyl/app/Http/Controllers/Admin/NodesController.php"
B=$(ls "$F".bak_2???-* 2>/dev/null | sort | head -n1)
if [ -n "$B" ]; then cp "$B" "$F" && echo "✅ Dipulihkan dari $B"; else echo "⚠️ Backup tidak ada, dilewati: $F"; fi
cd /var/www/pterodactyl && php artisan view:clear </dev/null
__KRUZZY_11__
}

p12() {
bash <<'__KRUZZY_12__'
#!/bin/bash
F="/var/www/pterodactyl/app/Http/Controllers/Admin/ApiController.php"
B=$(ls "$F".bak_2???-* 2>/dev/null | sort | head -n1)
if [ -n "$B" ]; then cp "$B" "$F" && echo "✅ Dipulihkan dari $B"; else echo "⚠️ Backup tidak ada, dilewati: $F"; fi
cd /var/www/pterodactyl && php artisan view:clear </dev/null
__KRUZZY_12__
}

p13() {
bash <<'__KRUZZY_13__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
sed -i '/^@if(Auth::user()->id !== 1)$/{N;/protect-menu/{:a;/\n@endif$/!{N;ba};d}}' "$L"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Menu ditampilkan lagi"
__KRUZZY_13__
}

p14() {
bash <<'__KRUZZY_14__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/nests"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Nests dilepas"
__KRUZZY_14__
}

p15() {
bash <<'__KRUZZY_15__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/databases"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Databases dilepas"
__KRUZZY_15__
}

p16() {
bash <<'__KRUZZY_16__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/mounts"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Mounts dilepas"
__KRUZZY_16__
}

p17() {
bash <<'__KRUZZY_17__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/locations"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Locations dilepas"
__KRUZZY_17__
}

p18() {
bash <<'__KRUZZY_18__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/nodes"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Nodes dilepas"
__KRUZZY_18__
}

p19() {
bash <<'__KRUZZY_19__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f "$P/storage/app/protect/servers"
if [ -z "$(ls -A "$P/storage/app/protect" 2>/dev/null)" ]; then
sed -i '/ProtectAdmin::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAdmin.php"
fi
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Anti intip Detail Server Orang dilepas"
rm -f /var/www/pterodactyl/storage/app/protect/intip
__KRUZZY_19__
}

alert_popup() {
bash <<'__ALERT__'
#!/bin/bash
P="/var/www/pterodactyl"
L="$P/resources/views/layouts/admin.blade.php"
rm -f /etc/cron.d/kruzzy-protect /usr/local/bin/kruzzy-heal /var/www/pterodactyl/storage/app/protect/intip
sed -i '/ProtectServer::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectServer.php"
sed -i '/ProtectAlert::class/d' "$P/app/Http/Kernel.php"
rm -f "$P/app/Http/Middleware/ProtectAlert.php"
sed -i "/^@if(session('protect_pesan'))$/,/^@endif$/d" "$L"
sed -i "/@include('protect.popup')/d" "$L" "$P/resources/views/templates/wrapper.blade.php"
rm -f "$P/resources/views/protect/popup.blade.php" "$P/storage/app/protect_developer" "$P/storage/app/protect_sapaan" "$P/config/protect_teks.php"
cd "$P" && php artisan config:clear </dev/null && php artisan view:clear </dev/null
echo "✅ Alert dilepas"
__ALERT__
}

while true; do
echo; echo "===== KRUZZY UNPROTECT ====="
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
[ "$pilih" = "0" ] && semua=1 && pilih="19 18 17 16 15 14 13 12 11 10 9 8 7 6 5 4 3 2 1"
:
[[ " $pilih " == *" 13 "* && $semua = 0 ]] && pilih="$pilih 14 15 16 17 18"
for n in $pilih; do
  if [[ "$n" =~ ^([1-9]|1[0-9])$ ]]; then echo; echo ">>> [$n]"; "p$n" || echo "❌ [$n] gagal"; else echo "Pilihan $n tidak ada"; fi
done
[ "$semua" = 1 ] && alert_popup
done
echo "Keluar."
